package origin

import (
	"bytes"
	"encoding/binary"
)

// isComplete walks a file's own structure from its signature to its end marker. It catches a file cut
// short at the host, which arrives with a correct HTTP length. It decodes no pixels and checks no
// checksums or dimensions, so the reader must still validate the image. Bytes after the end are allowed,
// because cameras and editors add them.
func isComplete(mediaType string, data []byte) bool {
	switch mediaType {
	case "image/png":
		return isCompletePNG(data)
	case "image/jpeg":
		return isCompleteJPEG(data)
	case "image/gif":
		return isCompleteGIF(data)
	case "image/webp":
		return isCompleteWebP(data)
	}
	return false
}

// skip drops the first count bytes, or reports false if there aren't that many.
func skip(data []byte, count uint64) ([]byte, bool) {
	if count > uint64(len(data)) {
		return nil, false
	}
	return data[count:], true
}

// A PNG is a signature, then chunks of length, type, data and checksum from IHDR to IEND.
func isCompletePNG(data []byte) bool {
	const signature, headerBytes = 8, 13
	rest, ok := skip(data, signature)
	if !ok || len(rest) < 8 || binary.BigEndian.Uint32(rest) != headerBytes || string(rest[4:8]) != "IHDR" {
		return false
	}
	pixels := false
	for len(rest) >= 8 {
		size, kind := uint64(binary.BigEndian.Uint32(rest)), string(rest[4:8])
		if rest, ok = skip(rest, 8+size+4); !ok {
			return false
		}
		switch kind {
		case "IDAT":
			pixels = pixels || size > 0
		case "IEND":
			return pixels
		}
	}
	return false
}

// A JPEG is a run of markers from SOI to EOI. Walking the segments skips a thumbnail's own EOI.
func isCompleteJPEG(data []byte) bool {
	const firstRestart, lastRestart, endOfImage, startOfScan = 0xD0, 0xD7, 0xD9, 0xDA
	rest, ok := skip(data, 2)
	frame, scan := false, false
	for ok {
		// Compressed data holds no unescaped marker, so the next one ends it.
		if _, rest, ok = bytes.Cut(rest, []byte{0xFF}); !ok {
			return false
		}
		for len(rest) > 0 && rest[0] == 0xFF {
			rest = rest[1:]
		}
		if len(rest) == 0 {
			return false
		}
		marker := rest[0]
		rest = rest[1:]
		switch {
		case marker == endOfImage:
			return frame && scan
		case marker <= 0x01, marker >= firstRestart && marker <= lastRestart:
			continue // An escaped byte, or a marker without a segment.
		case marker == startOfScan:
			scan = true
		case marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC:
			frame = true
		}
		if len(rest) < 2 || binary.BigEndian.Uint16(rest) < 2 {
			return false
		}
		rest, ok = skip(rest, uint64(binary.BigEndian.Uint16(rest)))
	}
	return false
}

// A GIF is a header, then extensions and images made of length-prefixed blocks, then a trailer.
func isCompleteGIF(data []byte) bool {
	const headerBytes, extension, picture, trailer = 13, 0x21, 0x2C, 0x3B
	if len(data) < headerBytes {
		return false
	}
	rest, ok := skip(data, headerBytes+colorTableBytes(data[10]))
	pixels := false
	for ok && len(rest) > 0 {
		switch rest[0] {
		case trailer:
			return pixels
		case extension:
			rest, ok = skip(rest, 2)
		case picture:
			if len(rest) < 10 {
				return false
			}
			rest, ok = skip(rest, 10+colorTableBytes(rest[9])+1)
			pixels = pixels || len(rest) > 0 && rest[0] > 0
		default:
			return false
		}
		for ok && len(rest) > 0 && rest[0] > 0 {
			rest, ok = skip(rest, 1+uint64(rest[0]))
		}
		if ok {
			rest, ok = skip(rest, 1)
		}
	}
	return false
}

func colorTableBytes(flags byte) uint64 {
	if flags&0x80 == 0 {
		return 0
	}
	return 3 << (flags&7 + 1)
}

// A WebP is a RIFF container that states its whole length, then chunks of type, length and data.
func isCompleteWebP(data []byte) bool {
	const riffBytes, chunkBytes = 8, 8
	if len(data) < riffBytes+4 {
		return false
	}
	size := uint64(binary.LittleEndian.Uint32(data[4:]))
	if size < 4 || size > uint64(len(data)-riffBytes) {
		return false
	}
	rest, pixels := data[riffBytes+4:riffBytes+size], false
	for len(rest) > 0 {
		if len(rest) < chunkBytes {
			return false
		}
		size, kind := uint64(binary.LittleEndian.Uint32(rest[4:])), string(rest[:4])
		var ok bool
		if rest, ok = skip(rest, chunkBytes+size); !ok {
			return false
		}
		if size%2 == 1 && len(rest) > 0 {
			rest = rest[1:]
		}
		pixels = pixels || size > 0 && (kind == "VP8 " || kind == "VP8L" || kind == "ANMF")
	}
	return pixels
}
