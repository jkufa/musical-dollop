package gateway

import (
	"context"
	"io"
	"net/http"
	"slices"
	"strconv"
	"time"

	"golang.org/x/time/rate"

	"delight/imagegateway/internal/origin"
	"delight/imagegateway/internal/spent"
	"delight/imagegateway/internal/wire"
)

const (
	// pace is the grid that sealed replies leave on. The reader's preview uses the same one.
	pace = 250 * time.Millisecond
	// claimTimeout bounds a slow disk. A claim that misses it is refused.
	claimTimeout = 3 * time.Second
)

// Outcomes the gateway counts. The first group is visible to the relay. The rest is sealed.
const (
	outcomeMisdirected = "misdirected"
	outcomeUnreadable  = "unreadable"
	outcomeBusy        = "busy"
	outcomeStopped     = "stopped"

	outcomeCover      = "cover"
	outcomeImage      = "image"
	outcomeMalformed  = "malformed"
	outcomeRepeated   = "repeated"
	outcomeStale      = "stale"
	outcomeFull       = "full"
	outcomeExhausted  = "exhausted"
	outcomeStoreError = "storeError"
	outcomeUnlisted   = "unlisted"
	outcomeFetchError = "fetchError"
	outcomeAbandoned  = "abandoned"
)

var outcomes = append([]string{
	outcomeMisdirected, outcomeUnreadable, outcomeBusy, outcomeStopped,
	outcomeCover, outcomeImage, outcomeMalformed, outcomeRepeated, outcomeStale, outcomeFull, outcomeExhausted,
	outcomeStoreError, outcomeUnlisted, outcomeFetchError, outcomeAbandoned,
}, replyLabels()...)

func replyLabels() []string {
	labels := make([]string, 0, len(wire.SealedReplyBytes()))
	for _, size := range wire.SealedReplyBytes() {
		labels = append(labels, "reply"+strconv.Itoa(size))
	}
	return labels
}

type claims interface {
	Claim(ctx context.Context, encapsulated []byte, sent, now time.Time) (spent.Verdict, error)
	Paused(ctx context.Context) (bool, error)
}

type handler struct {
	path     string
	opener   wire.Opener
	claims   claims
	fetcher  *origin.Fetcher
	slots    chan struct{}
	arrivals *rate.Limiter
	tally    *Tally
	now      func() time.Time
}

type answer struct {
	status  int
	outcome string
	body    []byte
}

// ServeHTTP gives the relay a bare status until a request opens. After that every answer is a sealed
// reply on the pacing grid, so the relay can't tell a refusal from a cover or a small image.
func (h *handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	arrival := time.Now()
	if status := h.misdirected(r); status != 0 {
		h.refuse(w, status, outcomeMisdirected)
		return
	}
	select {
	case h.slots <- struct{}{}:
		defer func() { <-h.slots }()
	default:
		h.refuse(w, http.StatusServiceUnavailable, outcomeBusy)
		return
	}
	if !h.arrivals.Allow() {
		h.refuse(w, http.StatusServiceUnavailable, outcomeBusy)
		return
	}
	if paused, err := h.paused(r.Context()); paused || err != nil {
		h.refuse(w, http.StatusServiceUnavailable, outcomeStopped)
		return
	}
	sealed, err := io.ReadAll(io.LimitReader(r.Body, wire.SealedRequestBytes+1))
	if err != nil {
		h.refuse(w, http.StatusBadRequest, outcomeMisdirected)
		return
	}
	request, err := h.opener.Open(sealed)
	if err != nil {
		h.refuse(w, http.StatusUnprocessableEntity, outcomeUnreadable)
		return
	}
	answer := h.answer(r.Context(), request)
	reply, err := request.Seal(answer.status, answer.body)
	if err != nil {
		h.refuse(w, http.StatusInternalServerError, outcomeFetchError)
		return
	}
	if !wait(r.Context(), arrival) {
		h.tally.add(outcomeAbandoned, 0)
		return
	}
	h.tally.add(answer.outcome, len(reply))
	header := w.Header()
	header.Set("Content-Type", wire.ResponseType)
	header.Set("Content-Length", strconv.Itoa(len(reply)))
	header.Set("Cache-Control", "no-store")
	_, _ = w.Write(reply) // The relay has gone if this fails, and nobody is left to tell.
}

func (h *handler) misdirected(r *http.Request) int {
	switch {
	case r.RequestURI != h.path:
		return http.StatusNotFound
	case r.Method != http.MethodPost:
		return http.StatusMethodNotAllowed
	case !slices.Equal(r.Header.Values("Content-Type"), []string{wire.RequestType}),
		len(r.Header.Values("Content-Encoding")) > 0:
		return http.StatusUnsupportedMediaType
	case r.ContentLength > wire.SealedRequestBytes:
		return http.StatusRequestEntityTooLarge
	case r.ContentLength >= 0 && r.ContentLength != wire.SealedRequestBytes:
		return http.StatusBadRequest
	}
	return 0
}

func (h *handler) refuse(w http.ResponseWriter, status int, outcome string) {
	h.tally.add(outcome, 0)
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
}

func (h *handler) paused(ctx context.Context) (bool, error) {
	ctx, cancel := context.WithTimeout(ctx, claimTimeout)
	defer cancel()
	return h.claims.Paused(ctx)
}

func (h *handler) answer(ctx context.Context, request *wire.Request) answer {
	if !request.WellFormed {
		return answer{status: http.StatusBadRequest, outcome: outcomeMalformed}
	}
	if refusal, refused := h.claim(ctx, request); refused {
		return refusal
	}
	if request.IsCover() {
		return answer{status: http.StatusNoContent, outcome: outcomeCover}
	}
	target, listed := h.fetcher.Find(request.Authority, request.Path)
	if !listed {
		return answer{status: http.StatusForbidden, outcome: outcomeUnlisted}
	}
	image, err := h.fetcher.Fetch(ctx, target)
	if err != nil {
		return answer{status: http.StatusBadGateway, outcome: outcomeFetchError}
	}
	return answer{status: http.StatusOK, outcome: outcomeImage, body: image}
}

func (h *handler) claim(ctx context.Context, request *wire.Request) (answer, bool) {
	ctx, cancel := context.WithTimeout(ctx, claimTimeout)
	defer cancel()
	verdict, err := h.claims.Claim(ctx, request.Encapsulated(), request.Date, h.now())
	if err != nil {
		return answer{status: http.StatusServiceUnavailable, outcome: outcomeStoreError}, true
	}
	switch verdict {
	case spent.Accepted:
		return answer{}, false
	case spent.Replayed:
		return answer{status: http.StatusBadRequest, outcome: outcomeRepeated}, true
	case spent.Stale:
		return answer{status: http.StatusBadRequest, outcome: outcomeStale}, true
	case spent.Full:
		return answer{status: http.StatusServiceUnavailable, outcome: outcomeFull}, true
	case spent.Exhausted:
		return answer{status: http.StatusServiceUnavailable, outcome: outcomeExhausted}, true
	case spent.Paused:
		return answer{status: http.StatusServiceUnavailable, outcome: outcomeStopped}, true
	}
	return answer{status: http.StatusServiceUnavailable, outcome: outcomeStoreError}, true
}

// wait holds a reply until the next mark on the grid. It reports false if the relay leaves first.
func wait(ctx context.Context, arrival time.Time) bool {
	elapsed := time.Since(arrival)
	timer := time.NewTimer(elapsed.Truncate(pace) + pace - elapsed)
	defer timer.Stop()
	select {
	case <-timer.C:
		return true
	case <-ctx.Done():
		return false
	}
}
