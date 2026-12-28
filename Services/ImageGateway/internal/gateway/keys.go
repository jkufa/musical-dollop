package gateway

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"slices"
	"syscall"
	"time"

	"delight/imagegateway/internal/spent"
	"delight/imagegateway/internal/wire"
)

// keyFile is a gateway private key at rest. Store ties it to the claims made against it: a key that
// moved to a new or empty store would accept old requests again.
type keyFile struct {
	ID      byte      `json:"id"`
	Store   string    `json:"store"`
	Created time.Time `json:"created"`
	Private []byte    `json:"private"`
}

// writeKey makes a key that only its owner can read, and never replaces one.
func writeKey(path, store string, id byte, now time.Time) error {
	private, err := wire.NewPrivateKey()
	if err != nil {
		return err
	}
	encoded, err := json.Marshal(keyFile{ID: id, Store: store, Created: now.UTC().Truncate(time.Second), Private: private})
	if err != nil {
		return err
	}
	file, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("create the private key: %w", reason(err))
	}
	_, err = file.Write(append(encoded, '\n'))
	if err = errors.Join(err, file.Sync(), file.Close()); err != nil {
		return fmt.Errorf("write the private key: %w", errors.Join(reason(err), reason(os.Remove(path))))
	}
	return nil
}

func readKeys(paths []string) ([]*wire.Key, string, error) {
	if len(paths) == 0 || len(paths) > maxKeys {
		return nil, "", at("keys", fmt.Errorf("list between 1 and %d private keys", maxKeys))
	}
	keys, stores := make([]*wire.Key, 0, len(paths)), make([]string, 0, len(paths))
	for index, path := range paths {
		key, store, err := readKey(path)
		if err != nil {
			return nil, "", at(fmt.Sprintf("keys[%d]", index), err)
		}
		keys, stores = append(keys, key), append(stores, store)
	}
	if len(slices.Compact(stores)) > 1 {
		return nil, "", at("keys", errors.New("the keys belong to different claim stores"))
	}
	if _, err := wire.NewOpener(keys); err != nil {
		return nil, "", at("keys", err)
	}
	return keys, stores[0], nil
}

// readKey returns a key and the store it's bound to. A key that names no store is refused by itself,
// because a second key's store says nothing about where the first one was used.
func readKey(path string) (*wire.Key, string, error) {
	encoded, err := readPrivate(path)
	if err != nil {
		return nil, "", err
	}
	var file keyFile
	if err := json.Unmarshal(encoded, &file); err != nil {
		return nil, "", errors.New("the file isn't a gateway key")
	}
	if !spent.IsID(file.Store) {
		return nil, "", errors.New("the key doesn't name its claim store, so make a new one with keygen")
	}
	key, err := wire.LoadKey(file.ID, file.Private)
	if err != nil {
		return nil, "", errors.New("the file doesn't hold a valid X25519 private key")
	}
	return key, file.Store, nil
}

// readPrivate reads a secret only if it's a regular file that no other account can open.
func readPrivate(path string) ([]byte, error) {
	file, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, reason(err)
	}
	defer file.Close()
	if err := checkPrivate(file); err != nil {
		return nil, err
	}
	content, err := io.ReadAll(io.LimitReader(file, maxConfigBytes))
	return content, reason(err)
}

func checkPrivate(file *os.File) error {
	info, err := file.Stat()
	if err != nil {
		return reason(err)
	}
	owner, known := info.Sys().(*syscall.Stat_t)
	switch {
	case !info.Mode().IsRegular():
		return errors.New("a secret must be a regular file")
	case info.Mode().Perm()&0o077 != 0:
		return errors.New("other accounts can open this secret, so set its mode to 0600")
	case !known || int(owner.Uid) != os.Geteuid():
		return errors.New("this account must own the secret")
	}
	return nil
}
