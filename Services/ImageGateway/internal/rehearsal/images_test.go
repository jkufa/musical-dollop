package rehearsal

import (
	"bytes"
	"image/gif"
	"net/http"
	"testing"
)

func TestEdgeImagesAreCompleteAndExact(t *testing.T) {
	for _, length := range NameEdges {
		if host := EdgeHost(length); len(host) != length {
			t.Errorf("%s has %d bytes, not %d", host, len(host), length)
		}
		for _, size := range ReplyEdges {
			path := EdgePath(length, size)
			picture, err := Picture(path)
			if err != nil {
				t.Fatal(err)
			}
			if len(path) != length || len(picture) != size || http.DetectContentType(picture) != "image/gif" {
				t.Errorf("%s has %d bytes and an image of %d", path, len(path), len(picture))
			}
			rest := bytes.NewReader(picture)
			if decoded, err := gif.DecodeAll(rest); err != nil || len(decoded.Image) != 1 || rest.Len() != 0 {
				t.Errorf("%s isn't one complete GIF: %v, %d bytes left", path, err, rest.Len())
			}
		}
	}
	// Block sizes wrap at 256, so try every remainder.
	for size := 40; size < 600; size++ {
		picture, err := sizedGIF(size)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := gif.DecodeAll(bytes.NewReader(picture)); err != nil || len(picture) != size {
			t.Errorf("a GIF of %d bytes has %d: %v", size, len(picture), err)
		}
	}
	if _, err := sizedGIF(39); err == nil {
		t.Error("a size too small to fill was accepted")
	}
}
