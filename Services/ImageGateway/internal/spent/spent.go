// Package spent remembers which sealed requests a gateway has already accepted.
//
// Every copy of the gateway on one host opens the same SQLite file. A request counts as accepted
// only after its claim is committed to disk, so a crash can lose a request but never repeat one.
package spent

import (
	"cmp"
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"syscall"
	"time"

	"modernc.org/sqlite"
)

// idBytes is the length of a store's random name.
const idBytes = 16

// Window is how far a request's date may sit from the gateway's clock, in either direction.
const Window = 300 * time.Second

const (
	applicationID = 0x44_4c_47_57
	schemaVersion = 1
	schema        = `
		CREATE TABLE state (
			row INTEGER PRIMARY KEY CHECK (row = 1),
			id TEXT NOT NULL,
			paused INTEGER NOT NULL DEFAULT 0,
			clock INTEGER NOT NULL,
			day TEXT NOT NULL DEFAULT '',
			accepted INTEGER NOT NULL DEFAULT 0
		) STRICT;
		CREATE TABLE claims (
			encapsulated BLOB PRIMARY KEY CHECK (length(encapsulated) = 32),
			expires INTEGER NOT NULL
		) STRICT, WITHOUT ROWID;
		CREATE INDEX claims_by_expiry ON claims (expires);`
)

// Verdict says what became of a claim.
type Verdict string

const (
	Accepted  Verdict = "accepted"
	Replayed  Verdict = "replayed"
	Stale     Verdict = "stale"
	Full      Verdict = "full"
	Exhausted Verdict = "exhausted"
	Paused    Verdict = "paused"
)

// Limits bound the file's size and the work accepted in one UTC day across every copy.
type Limits struct {
	Claims int
	Daily  int
}

// Store is one open claim file.
type Store struct {
	db     *sql.DB
	id     string
	limits Limits
}

// Status describes a store without naming any request.
type Status struct {
	ID     string
	Paused bool
	Claims int
	// Accepted counts the current UTC day's requests.
	Accepted int
	// Clock is the latest time the store has seen.
	Clock time.Time
}

// plain keeps the cause of an error and drops what it quotes. System errors repeat the store's path, and
// database errors can repeat what's in the file.
func plain(err error) error {
	var number syscall.Errno
	var database *sqlite.Error
	switch {
	case err == nil:
		return nil
	case errors.As(err, &number):
		return number
	case errors.As(err, &database):
		code := database.Code()
		return errors.New(cmp.Or(
			sqlite.ErrorCodeString[code], sqlite.ErrorCodeString[code&0xff], fmt.Sprintf("SQLite error %d", code)))
	}
	return errors.New("the store didn't answer as expected")
}

// Create makes a new, empty store. It never replaces an existing file.
func Create(path string, now time.Time) error {
	file, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return plain(err)
	}
	if err := file.Close(); err != nil {
		return plain(err)
	}
	if err := initialize(path, now); err != nil {
		return errors.Join(plain(err), plain(os.Remove(path)))
	}
	directory, err := os.Open(filepath.Dir(path))
	if err != nil {
		return plain(err)
	}
	return errors.Join(plain(directory.Sync()), plain(directory.Close()))
}

func initialize(path string, now time.Time) error {
	db, err := connect(path)
	if err != nil {
		return err
	}
	defer db.Close()
	id := make([]byte, idBytes)
	if _, err := rand.Read(id); err != nil {
		return err
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	header := fmt.Sprintf("PRAGMA application_id = %d; PRAGMA user_version = %d;", applicationID, schemaVersion)
	if _, err := tx.Exec(schema + header); err != nil {
		return err
	}
	if _, err := tx.Exec(
		"INSERT INTO state (row, id, clock) VALUES (1, ?, ?)", hex.EncodeToString(id), now.Unix(),
	); err != nil {
		return err
	}
	return tx.Commit()
}

func connect(path string) (*sql.DB, error) {
	options := url.Values{
		"mode":    {"rw"},
		"_txlock": {"immediate"},
		"_pragma": {
			"busy_timeout(2000)", "journal_mode(WAL)", "synchronous(FULL)", "temp_store(MEMORY)", "trusted_schema(OFF)",
			"secure_delete(ON)", // Forgotten claims are overwritten in the file.
		},
	}
	address := url.URL{Scheme: "file", Path: path, RawQuery: options.Encode()}
	db, err := sql.Open("sqlite", address.String())
	if err != nil {
		return nil, err
	}
	// One connection queues this copy's claims in order. The file lock orders them between copies.
	db.SetMaxOpenConns(1)
	return db, nil
}

// Open uses an existing store. A missing, damaged or unfamiliar file is an error, never a fresh start.
func Open(path string, limits Limits) (*Store, error) {
	if !filepath.IsAbs(path) {
		return nil, errors.New("the store needs an absolute path")
	}
	if _, err := os.Stat(path); err != nil {
		return nil, plain(err)
	}
	db, err := connect(path)
	if err != nil {
		return nil, plain(err)
	}
	store := &Store{db: db, limits: limits}
	if err := store.verify(); err != nil {
		return nil, errors.Join(err, plain(db.Close()))
	}
	return store, nil
}

func (s *Store) verify() error {
	var application, version int
	var journal, health string
	for pragma, value := range map[string]any{
		"application_id": &application, "user_version": &version, "journal_mode": &journal, "quick_check": &health,
	} {
		if err := s.db.QueryRow("PRAGMA " + pragma).Scan(value); err != nil {
			return fmt.Errorf("read the store: %w", plain(err))
		}
	}
	switch {
	case application != applicationID || version != schemaVersion:
		return errors.New("the file isn't a claim store this version understands")
	case journal != "wal":
		return errors.New("the store's file system doesn't support write-ahead logging")
	case health != "ok":
		return errors.New("the store is damaged")
	}
	if err := s.db.QueryRow("SELECT id FROM state").Scan(&s.id); err != nil {
		return fmt.Errorf("read the store: %w", plain(err))
	}
	if !IsID(s.id) {
		return errors.New("the store is damaged")
	}
	return nil
}

// IsID reports whether a value could name a store. An empty or missing name can't.
func IsID(value string) bool {
	decoded, err := hex.DecodeString(value)
	return err == nil && len(decoded) == idBytes
}

// Close releases the file.
func (s *Store) Close() error { return s.db.Close() }

// ID names this store. Gateway keys record it, so a key can't be paired with an empty replacement.
func (s *Store) ID() string { return s.id }

// Claim accepts a request at most once, however many copies ask and whenever they restart.
func (s *Store) Claim(ctx context.Context, encapsulated []byte, sent, now time.Time) (Verdict, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	clock, paused, err := advance(ctx, tx, now)
	if err != nil {
		return "", err
	}
	if paused {
		return Paused, nil
	}
	if age := clock.Sub(sent); age > Window || age < -Window {
		return Stale, nil
	}
	inserted, err := tx.ExecContext(
		ctx, "INSERT INTO claims (encapsulated, expires) VALUES (?, ?) ON CONFLICT DO NOTHING",
		encapsulated, sent.Add(Window).Unix())
	if err != nil {
		return "", err
	}
	if added, err := inserted.RowsAffected(); err != nil || added == 0 {
		return Replayed, err
	}
	var claims, accepted int
	if err := tx.QueryRowContext(ctx, "SELECT count(*) FROM claims").Scan(&claims); err != nil {
		return "", err
	}
	if claims > s.limits.Claims {
		return Full, nil
	}
	if err := tx.QueryRowContext(
		ctx, `UPDATE state SET accepted = iif(day = ?1, accepted + 1, 1), day = ?1 RETURNING accepted`, day(clock),
	).Scan(&accepted); err != nil {
		return "", err
	}
	if accepted > s.limits.Daily {
		return Exhausted, nil
	}
	if err := tx.Commit(); err != nil {
		return "", err
	}
	return Accepted, nil
}

// day names the UTC day that a daily count belongs to.
func day(clock time.Time) string { return clock.UTC().Format(time.DateOnly) }

// advance forgets expired claims. The store's clock never runs backward, because a host clock that
// did would make a forgotten request look new.
func advance(ctx context.Context, tx *sql.Tx, now time.Time) (time.Time, bool, error) {
	var clock int64
	var paused bool
	if err := tx.QueryRowContext(
		ctx, "UPDATE state SET clock = max(clock, ?) RETURNING clock, paused", now.Unix(),
	).Scan(&clock, &paused); err != nil {
		return time.Time{}, false, err
	}
	_, err := tx.ExecContext(ctx, "DELETE FROM claims WHERE expires < ?", clock)
	return time.Unix(clock, 0), paused, err
}

// Expire removes old claims when no traffic would.
func (s *Store) Expire(ctx context.Context, now time.Time) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, _, err := advance(ctx, tx, now); err != nil {
		return err
	}
	return tx.Commit()
}

// SetPaused stops or restarts every copy that shares this store.
func (s *Store) SetPaused(ctx context.Context, paused bool) error {
	_, err := s.db.ExecContext(ctx, "UPDATE state SET paused = ?", paused)
	return plain(err)
}

// Paused reports whether an operator has stopped the service.
func (s *Store) Paused(ctx context.Context) (bool, error) {
	var paused bool
	err := s.db.QueryRowContext(ctx, "SELECT paused FROM state").Scan(&paused)
	return paused, err
}

// Status counts what the store holds. It changes nothing, so an idle store's clock and day may be old.
// The daily count is for the day that a claim made now would fall on.
func (s *Store) Status(ctx context.Context, now time.Time) (Status, error) {
	status := Status{ID: s.id}
	var clock int64
	var counted string
	if err := s.db.QueryRowContext(
		ctx, "SELECT paused, clock, day, accepted, (SELECT count(*) FROM claims) FROM state",
	).Scan(&status.Paused, &clock, &counted, &status.Accepted, &status.Claims); err != nil {
		return Status{}, plain(err)
	}
	status.Clock = time.Unix(clock, 0).UTC()
	if counted != day(time.Unix(max(clock, now.Unix()), 0)) {
		status.Accepted = 0
	}
	return status, nil
}
