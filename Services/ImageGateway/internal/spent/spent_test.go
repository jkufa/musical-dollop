package spent

import (
	"context"
	"database/sql"
	"encoding/binary"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

var (
	noon     = time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)
	generous = Limits{Claims: 1_000, Daily: 1_000}
)

func key(number int) []byte {
	return append(make([]byte, 24), binary.BigEndian.AppendUint64(nil, uint64(number))...)
}

func create(t testing.TB) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "claims.db")
	if err := Create(path, noon); err != nil {
		t.Fatal(err)
	}
	return path
}

func open(t testing.TB, path string, limits Limits) *Store {
	t.Helper()
	store, err := Open(path, limits)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	return store
}

func expect(t testing.TB, store *Store, number int, sent, now time.Time, want Verdict) {
	t.Helper()
	verdict, err := store.Claim(t.Context(), key(number), sent, now)
	if err != nil || verdict != want {
		t.Errorf("claim %d at %s: got %q and %v, want %q", number, now.Format(time.TimeOnly), verdict, err, want)
	}
}

func TestAClaimSucceedsOnceAcrossReopening(t *testing.T) {
	path := create(t)
	store := open(t, path, generous)
	expect(t, store, 1, noon, noon, Accepted)
	expect(t, store, 1, noon, noon, Replayed)
	expect(t, store, 1, noon.Add(time.Minute), noon, Replayed)
	if err := store.Close(); err != nil {
		t.Fatal(err)
	}
	again := open(t, path, generous)
	expect(t, again, 1, noon, noon, Replayed)
	expect(t, again, 2, noon, noon, Accepted)
}

func TestClaimsLastExactlyAsLongAsTheirRequests(t *testing.T) {
	store := open(t, create(t), generous)
	expect(t, store, 1, noon, noon, Accepted)
	expect(t, store, 1, noon, noon.Add(Window), Replayed)
	expect(t, store, 1, noon, noon.Add(Window+time.Second), Stale)
	expect(t, store, 2, noon.Add(-Window-time.Second), noon, Stale)

	future := noon.Add(20 * time.Minute)
	expect(t, store, 3, future.Add(Window+time.Second), future, Stale)
	expect(t, store, 3, future.Add(Window), future, Accepted)
	expect(t, store, 3, future.Add(Window), future.Add(2*Window), Replayed)
	expect(t, store, 3, future.Add(Window), future.Add(2*Window+time.Second), Stale)
	if err := store.Expire(t.Context(), future.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	if status, err := store.Status(t.Context(), future); err != nil || status.Claims != 0 {
		t.Errorf("%d claims outlived their window, %v", status.Claims, err)
	}
}

func TestAClockThatMovesBackNeverReopensAForgottenRequest(t *testing.T) {
	path := create(t)
	store := open(t, path, generous)
	expect(t, store, 1, noon, noon, Accepted)
	if err := store.Expire(t.Context(), noon.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	expect(t, store, 1, noon, noon, Stale)
	_ = store.Close()
	expect(t, open(t, path, generous), 1, noon, noon, Stale)
}

func TestLimitsRefuseWithoutForgetting(t *testing.T) {
	store := open(t, create(t), Limits{Claims: 2, Daily: 3})
	expect(t, store, 1, noon, noon, Accepted)
	expect(t, store, 2, noon, noon, Accepted)
	expect(t, store, 3, noon, noon, Full)
	expect(t, store, 1, noon, noon, Replayed)

	later := noon.Add(Window + time.Minute)
	expect(t, store, 3, later, later, Accepted)
	expect(t, store, 4, later, later, Exhausted)
	tomorrow := noon.Add(24 * time.Hour)
	expect(t, store, 5, tomorrow, tomorrow, Accepted)
	if status, err := store.Status(t.Context(), tomorrow); err != nil || status.Accepted != 1 {
		t.Errorf("the new day started at %d, %v", status.Accepted, err)
	}
}

func TestTheDailyCountIsAlwaysTodays(t *testing.T) {
	path := create(t)
	store := open(t, path, generous)
	counted := func(store *Store, now, clock time.Time, want int) {
		t.Helper()
		status, err := store.Status(t.Context(), now)
		if err != nil || status.Accepted != want || !status.Clock.Equal(clock) {
			t.Errorf("at %s: %d used today and a clock of %s, %v. Want %d", now, status.Accepted, status.Clock, err, want)
		}
	}
	counted(store, noon, noon, 0)
	expect(t, store, 1, noon, noon, Accepted)
	expect(t, store, 2, noon, noon, Accepted)
	midnight := noon.Add(12 * time.Hour)
	counted(store, noon, noon, 2)
	counted(store, midnight.Add(-time.Second), noon, 2)
	counted(store, midnight.In(time.FixedZone("behind", -8*3600)), noon, 0)
	counted(store, noon.Add(48*time.Hour), noon, 0)
	counted(store, noon, noon, 2) // Reading the count changes nothing.

	// A stopped service leaves its last day in the file.
	_ = store.Close()
	again := open(t, path, generous)
	counted(again, noon.Add(48*time.Hour), noon, 0)

	// Housekeeping moves the store's clock without a claim. A host clock that then goes back can't undo it.
	later := noon.Add(48 * time.Hour)
	if err := again.Expire(t.Context(), later); err != nil {
		t.Fatal(err)
	}
	counted(again, later, later, 0)
	counted(again, noon, later, 0)
	expect(t, again, 3, later, noon, Accepted)
	counted(again, noon, later, 1)
}

func TestPausingReachesEveryCopy(t *testing.T) {
	path := create(t)
	first, second := open(t, path, generous), open(t, path, generous)
	if err := first.SetPaused(t.Context(), true); err != nil {
		t.Fatal(err)
	}
	if paused, err := second.Paused(t.Context()); !paused || err != nil {
		t.Errorf("the other copy didn't pause, %v", err)
	}
	expect(t, second, 1, noon, noon, Paused)
	if err := second.SetPaused(t.Context(), false); err != nil {
		t.Fatal(err)
	}
	expect(t, first, 1, noon, noon, Accepted)
}

func TestNeverStartsFromAMissingDamagedOrForeignFile(t *testing.T) {
	folder := t.TempDir()
	refused := func(name string) {
		t.Helper()
		if store, err := Open(filepath.Join(folder, name), generous); err == nil {
			_ = store.Close()
			t.Errorf("%s opened", name)
		}
	}
	refused("missing.db")
	if _, err := os.Stat(filepath.Join(folder, "missing.db")); !os.IsNotExist(err) {
		t.Error("opening a missing store created it")
	}
	for name, content := range map[string][]byte{"empty.db": nil, "noise.db": []byte(strings.Repeat("noise", 4_000))} {
		if err := os.WriteFile(filepath.Join(folder, name), content, 0o600); err != nil {
			t.Fatal(err)
		}
		refused(name)
	}
	path := create(t)
	if err := Create(path, noon); err == nil {
		t.Error("creating a store replaced an existing one")
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec("PRAGMA user_version = 2"); err != nil {
		t.Fatal(err)
	}
	_ = db.Close()
	if store, err := Open(path, generous); err == nil {
		_ = store.Close()
		t.Error("a store from another version opened")
	}
}

func TestAStoreThatCantWriteRefuses(t *testing.T) {
	path := create(t)
	store := open(t, path, generous)
	blocker, err := connect(path)
	if err != nil {
		t.Fatal(err)
	}
	defer blocker.Close()
	held, err := blocker.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer held.Rollback()
	ctx, cancel := context.WithTimeout(t.Context(), 100*time.Millisecond)
	defer cancel()
	if verdict, err := store.Claim(ctx, key(1), noon, noon); err == nil {
		t.Errorf("a locked store answered %q", verdict)
	}
}

// Two separate processes race for the same requests. One is killed partway and the claims carry on.
func TestProcessesShareEveryClaim(t *testing.T) {
	const requests, processes = 60, 4
	path := create(t)
	outputs := make([]string, processes)
	var group sync.WaitGroup
	for index := range processes {
		group.Go(func() {
			command := exec.Command(os.Args[0], "-test.run=^TestClaimEverything$", "-test.v")
			command.Env = append(os.Environ(), "CLAIM_STORE="+path, "CLAIM_COUNT="+strconv.Itoa(requests))
			output, err := command.CombinedOutput()
			if err != nil {
				t.Errorf("process %d: %v\n%s", index, err, output)
			}
			outputs[index] = string(output)
		})
	}
	group.Wait()
	winners := map[string]int{}
	for _, output := range outputs {
		for line := range strings.Lines(output) {
			if number, won := strings.CutPrefix(strings.TrimSpace(line), "claimed "); won {
				winners[number]++
			}
		}
	}
	for number := range requests {
		if count := winners[strconv.Itoa(number)]; count != 1 {
			t.Errorf("request %d was accepted %d times", number, count)
		}
	}
	store := open(t, path, generous)
	for number := range requests {
		expect(t, store, number, noon, noon, Replayed)
	}
}

func TestClaimEverything(t *testing.T) {
	path, helper := os.LookupEnv("CLAIM_STORE")
	if !helper {
		t.Skip("runs only as a helper process")
	}
	count, err := strconv.Atoi(os.Getenv("CLAIM_COUNT"))
	if err != nil {
		t.Fatal(err)
	}
	store := open(t, path, generous)
	var group sync.WaitGroup
	for number := range count {
		group.Go(func() {
			verdict, err := store.Claim(t.Context(), key(number), noon, noon)
			if err != nil {
				t.Error(err)
			}
			if verdict == Accepted {
				fmt.Printf("claimed %d\n", number)
			}
		})
	}
	group.Wait()
}

func BenchmarkClaim(b *testing.B) {
	path := create(b)
	store := open(b, path, Limits{Claims: 1 << 20, Daily: 1 << 30})
	for number := 0; b.Loop(); number++ {
		expect(b, store, number, noon, noon, Accepted)
	}
}
