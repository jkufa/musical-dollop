package origin_test

import (
	"bytes"
	"encoding/base64"
	"encoding/binary"
	"hash/crc32"
	"image"
	"image/color"
	"image/gif"
	"image/jpeg"
	"image/png"
	"net/http"
	"slices"
	"strconv"
	"testing"

	"delight/imagegateway/internal/origin"
)

type file struct {
	mediaType string
	data      []byte
}

// files holds one or more whole files of each accepted type. They're drawn here, except for WebP, which
// the standard library can't write.
func files(t testing.TB) map[string]file {
	t.Helper()
	picture := image.NewPaletted(image.Rect(0, 0, 40, 30), color.Palette{color.Black, color.White, color.RGBA{R: 200, A: 255}})
	for index := range picture.Pix {
		picture.Pix[index] = byte(index * index % 3)
	}
	drawn := func(encode func(*bytes.Buffer) error) []byte {
		var buffer bytes.Buffer
		if err := encode(&buffer); err != nil {
			t.Fatal(err)
		}
		return buffer.Bytes()
	}
	whole := map[string]file{
		"png":  {"image/png", drawn(func(b *bytes.Buffer) error { return png.Encode(b, picture) })},
		"jpeg": {"image/jpeg", drawn(func(b *bytes.Buffer) error { return jpeg.Encode(b, picture, nil) })},
		"gif":  {"image/gif", drawn(func(b *bytes.Buffer) error { return gif.Encode(b, picture, nil) })},
		"animated gif": {"image/gif", drawn(func(b *bytes.Buffer) error {
			return gif.EncodeAll(b, &gif.GIF{Image: []*image.Paletted{picture, picture}, Delay: []int{5, 5}})
		})},
	}
	for name, encoded := range map[string]string{
		"lossy webp":    "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA",
		"lossless webp": "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==",
		"alpha webp":    "UklGRkoAAABXRUJQVlA4WAoAAAAQAAAAAAAAAAAAQUxQSAwAAAARBxAR/Q9ERP8DAABWUDggGAAAABQBAJ0BKgEAAQAAAP4AAA3AAP7mtQAAAA==",
		"animated webp": "UklGRlIAAABXRUJQVlA4WAoAAAASAAAAAAAAAAAAQU5JTQYAAAD/////AABBTk1GJgAAAAAAAAAAAAAAAAAAAGQAAABWUDhMDQAAAC8AAAAQBxAREYiI/gcA",
	} {
		data, err := base64.StdEncoding.DecodeString(encoded)
		if err != nil {
			t.Fatal(err)
		}
		whole[name] = file{"image/webp", data}
	}
	// A camera's JPEG holds a thumbnail that ends before the photo does.
	photo, thumbnail := whole["jpeg"].data, whole["jpeg"].data
	segment := binary.BigEndian.AppendUint16([]byte{0xFF, 0xE1}, uint16(2+len(thumbnail)))
	whole["jpeg with a thumbnail"] = file{"image/jpeg", slices.Concat(photo[:2], segment, thumbnail, photo[2:])}
	whole["gif of 63 bytes"] = file{"image/gif", smallGIF(t, 63)}
	whole["png of 16,383 bytes"] = file{"image/png", paddedPNG(t, whole["png"].data, 16_383)}
	return whole
}

// smallGIF is one pixel with a comment that brings the file to an exact size.
func smallGIF(t testing.TB, size int) []byte {
	t.Helper()
	head := []byte("GIF89a\x01\x00\x01\x00\x80\x00\x00\x00\x00\x00\xFF\xFF\xFF")
	tail := []byte("\x2C\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02\x44\x01\x00\x3B")
	comment := bytes.Repeat([]byte("a"), size-len(head)-len(tail)-4)
	data := slices.Concat(head, []byte{0x21, 0xFE, byte(len(comment))}, comment, []byte{0}, tail)
	if _, err := gif.DecodeAll(bytes.NewReader(data)); err != nil || len(data) != size {
		t.Fatalf("the small GIF has %d bytes, %v", len(data), err)
	}
	return data
}

// paddedPNG adds a private, ignorable chunk after IHDR to bring the file to an exact size.
func paddedPNG(t testing.TB, whole []byte, size int) []byte {
	t.Helper()
	const headerEnd = 33
	body := append([]byte("raNd"), make([]byte, size-len(whole)-12)...)
	chunk := binary.BigEndian.AppendUint32(nil, uint32(len(body)-4))
	chunk = binary.BigEndian.AppendUint32(append(chunk, body...), crc32.ChecksumIEEE(body))
	data := slices.Concat(whole[:headerEnd], chunk, whole[headerEnd:])
	if _, err := png.Decode(bytes.NewReader(data)); err != nil || len(data) != size {
		t.Fatalf("the padded PNG has %d bytes, %v", len(data), err)
	}
	return data
}

func TestWholeFilesPassAndEveryCutFails(t *testing.T) {
	for name, file := range files(t) {
		if !origin.IsComplete(file.mediaType, file.data) {
			t.Errorf("%s was refused", name)
		}
		if !origin.IsComplete(file.mediaType, append(slices.Clone(file.data), "added by a camera"...)) {
			t.Errorf("%s was refused for the bytes after its end", name)
		}
		for length := range file.data {
			if origin.IsComplete(file.mediaType, file.data[:length]) {
				t.Errorf("%s passed with %d of its %d bytes", name, length, len(file.data))
			}
		}
		// Damage may go unnoticed here, but it mustn't read out of bounds.
		for index := range file.data {
			for _, value := range []byte{0x00, 0x7F, 0xFF} {
				damaged := slices.Clone(file.data)
				damaged[index] = value
				origin.IsComplete(file.mediaType, damaged)
			}
		}
	}
}

func TestFilesWithoutPixelsFail(t *testing.T) {
	whole := files(t)
	picture := whole["png"].data
	for name, file := range map[string]file{
		"png with no data":   {"image/png", slices.Concat(picture[:33], picture[len(picture)-12:])},
		"jpeg with no image": {"image/jpeg", []byte{0xFF, 0xD8, 0xFF, 0xD9}},
		"gif with no image":  {"image/gif", append(slices.Clone(whole["gif of 63 bytes"].data[:19]), 0x3B)},
		"webp with no image": {"image/webp", []byte("RIFF\x0C\x00\x00\x00WEBPVP8 \x00\x00\x00\x00")},
		"an unlisted type":   {"image/bmp", picture},
	} {
		if origin.IsComplete(file.mediaType, file.data) {
			t.Errorf("%s passed", name)
		}
	}
}

// Each reply has a correct length and type, so only the file itself can show that it was cut.
func TestCutFilesWithCorrectLengthsFail(t *testing.T) {
	whole, bodies := files(t), files(t)
	for name, file := range whole {
		bodies[name+", cut"] = cut(file, len(file.data)-1)
		bodies[name+", halved"] = cut(file, len(file.data)/2)
	}
	bodies["png signature"] = cut(bodies["png"], 8)
	bodies["jpeg signature"] = cut(bodies["jpeg"], 3)
	bodies["gif signature"] = cut(bodies["gif"], 6)
	bodies["webp signature"] = cut(bodies["lossy webp"], 16)

	paths := map[string]string{}
	images := make([]origin.Image, 0, len(bodies))
	for name := range bodies {
		path := "/" + strconv.Itoa(len(paths)) + ".img"
		paths[path] = name
		images = append(images, origin.Image{Path: path})
	}
	address, roots := serve(t, nil, func(w http.ResponseWriter, r *http.Request) {
		file := bodies[paths[r.URL.Path]]
		w.Header().Set("Content-Type", file.mediaType)
		w.Header().Set("Content-Length", strconv.Itoa(len(file.data)))
		_, _ = w.Write(file.data)
	})
	fetcher := list(address, roots, images, 1, 1)
	for path, name := range paths {
		body, err := fetcher.Fetch(t.Context(), find(t, fetcher, path))
		if _, valid := whole[name]; valid != (err == nil) || valid && !bytes.Equal(body, bodies[name].data) {
			t.Errorf("%s: got %d of %d bytes and %v", name, len(body), len(bodies[name].data), err)
		}
	}
}

func cut(whole file, length int) file { return file{whole.mediaType, whole.data[:length]} }
