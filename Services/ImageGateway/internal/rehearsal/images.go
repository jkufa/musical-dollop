package rehearsal

import (
	"bytes"
	"fmt"
	"hash/fnv"
	"image"
	"image/color"
	"image/gif"
	"image/png"
	"math/rand/v2"
	"slices"
	"strings"
)

// Lengths on both sides of each point where a length needs another byte. Apple's library changes size at
// 63 and 16,383, and most others one later. The Mac preview's tests ask for every pair.
var (
	NameEdges  = []int{62, 63, 64}
	ReplyEdges = []int{62, 63, 64, 16_382, 16_383, 16_384}
)

// EdgeHost is a host name of an exact length.
func EdgeHost(length int) string {
	const start, end = "images.", ".example"
	return start + strings.Repeat("a", length-len(start)-len(end)) + end
}

// EdgePath has an exact length and names an image of an exact size.
func EdgePath(length, imageBytes int) string {
	start, end := fmt.Sprintf("/edge/%d/", imageBytes), ".gif"
	return start + strings.Repeat("a", length-len(start)-len(end)) + end
}

// Sizes maps paths to noise images that need each of the four reply lengths.
var Sizes = map[string]image.Point{
	"/size/small.png":  {X: 64, Y: 64},
	"/size/medium.png": {X: 224, Y: 224},
	"/size/large.png":  {X: 480, Y: 480},
	"/size/huge.png":   {X: 980, Y: 1_000},
}

// Picture draws the same image for the same path. The Mac preview expects photos of 960 by 480.
func Picture(path string) ([]byte, error) {
	hash := fnv.New64a()
	_, _ = hash.Write([]byte(path))
	seed := hash.Sum64()
	if size, noisy := Sizes[path]; noisy {
		return encode(noise(size, seed), png.NoCompression)
	}
	var size int
	if _, err := fmt.Sscanf(path, "/edge/%d/", &size); err == nil {
		return sizedGIF(size)
	}
	if !strings.HasPrefix(path, "/photo/") {
		return nil, nil
	}
	return encode(landscape(image.Pt(960, 480), seed), png.BestCompression)
}

func encode(picture image.Image, level png.CompressionLevel) ([]byte, error) {
	var buffer bytes.Buffer
	err := (&png.Encoder{CompressionLevel: level}).Encode(&buffer, picture)
	return buffer.Bytes(), err
}

// sizedGIF draws one pixel and fills the file to an exact size with a comment. Every byte belongs to a
// complete GIF, so a strict decoder accepts it.
func sizedGIF(size int) ([]byte, error) {
	var buffer bytes.Buffer
	pixel := image.NewPaletted(image.Rect(0, 0, 1, 1), color.Palette{color.Black, color.White})
	if err := gif.Encode(&buffer, pixel, nil); err != nil {
		return nil, err
	}
	const head = 6 + 7 + 2*3 // The signature, the screen's description and two colors.
	comment, end := []byte{0x21, 0xfe}, []byte{0}
	room := size - buffer.Len() - len(comment) - len(end)
	if room < 2 || room > 1<<20 {
		return nil, fmt.Errorf("can't draw a GIF of %d bytes", size)
	}
	for room > 0 {
		// A block is its length and up to 255 bytes. One leftover byte couldn't hold a block of its own.
		block := min(room, 256)
		if room-block == 1 {
			block--
		}
		comment = append(append(comment, byte(block-1)), bytes.Repeat([]byte{'a'}, block-1)...)
		room -= block
	}
	picture := buffer.Bytes()
	return slices.Concat(picture[:head], comment, end, picture[head:]), nil
}

func noise(size image.Point, seed uint64) image.Image {
	picture := image.NewNRGBA(image.Rectangle{Max: size})
	source := rand.New(rand.NewPCG(seed, 0)) //nolint:gosec // Test pixels.
	for index := range picture.Pix {
		picture.Pix[index] = byte(source.Uint32())
	}
	return picture
}

func landscape(size image.Point, seed uint64) image.Image {
	palette := color.Palette{
		color.RGBA{R: byte(seed), G: 180, B: 160, A: 255}, color.RGBA{R: 90, G: byte(seed >> 8), B: 120, A: 255},
		color.RGBA{R: 40, G: 70, B: byte(seed >> 16), A: 255},
	}
	picture := image.NewPaletted(image.Rectangle{Max: size}, palette)
	for y := range size.Y {
		for x := range size.X {
			ridge := 200 + (x/3+int(seed%90))%120
			switch {
			case y > 360:
				picture.SetColorIndex(x, y, 2)
			case y > ridge:
				picture.SetColorIndex(x, y, 1)
			}
		}
	}
	return picture
}
