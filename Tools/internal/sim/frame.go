package sim

import (
	"crypto/md5"
	"encoding/binary"
	"fmt"
	"math"
)

func InspectBMP(data []byte, side bool) (string, bool, error) {
	if len(data) < 54 || string(data[:2]) != "BM" {
		return "", false, fmt.Errorf("invalid BMP")
	}
	offset := int(binary.LittleEndian.Uint32(data[10:14]))
	width := int(int32(binary.LittleEndian.Uint32(data[18:22])))
	height := int(int32(binary.LittleEndian.Uint32(data[22:26])))
	size := int(binary.LittleEndian.Uint16(data[28:30])) / 8
	rows := height
	if rows < 0 {
		rows = -rows
	}
	if width <= 0 || rows <= 0 || width > 4096 || rows > 4096 || (size != 3 && size != 4) {
		return "", false, fmt.Errorf("unsupported BMP dimensions or pixel format")
	}
	stride := (width*size + 3) / 4 * 4
	if offset < 0 || offset+rows*stride > len(data) {
		return "", false, fmt.Errorf("truncated BMP")
	}
	pixels := make([][]string, rows)
	for y := 0; y < rows; y++ {
		r := y
		if height > 0 {
			r = rows - 1 - y
		}
		pixels[y] = make([]string, width)
		for x := 0; x < width; x++ {
			i := offset + r*stride + x*size
			pixels[y][x] = string(data[i : i+size])
		}
	}
	left, my := int(math.RoundToEven(float64(width)*0.02)), int(math.RoundToEven(float64(rows)*0.08))
	right := width - left
	if side && rows > width {
		right = width - int(math.RoundToEven(float64(width)*0.2))
	}
	colors := map[string]bool{}
	for _, line := range pixels[my : rows-my] {
		for _, p := range line[left:right] {
			colors[p] = true
		}
	}
	blank := len(colors) <= 1
	heights := make([]int, width)
	best := 0
	bounds := [4]int{}
	for y, line := range pixels {
		for x := 0; x < width; x++ {
			if y > 0 && pixels[y-1][x] == line[x] {
				heights[x]++
			} else {
				heights[x] = 1
			}
		}
		for x := 0; x < width; {
			end := x
			for end < width && line[end] == line[x] {
				end++
			}
			var stack [][2]int
			for i := x; i <= end; i++ {
				current := 0
				if i < end {
					current = heights[i]
				}
				left := i
				for len(stack) > 0 && stack[len(stack)-1][1] >= current {
					v := stack[len(stack)-1]
					stack = stack[:len(stack)-1]
					left = v[0]
					h := v[1]
					if area := h * (i - left); area > best {
						best = area
						bounds = [4]int{left, y + 1 - h, i, y + 1}
					}
				}
				stack = append(stack, [2]int{left, current})
			}
			x = end
		}
	}
	inside := float64(bounds[0]) >= float64(width)*0.05 && float64(bounds[2]) <= float64(width)*0.95 && float64(bounds[1]) >= float64(rows)*0.05 && float64(bounds[3]) <= float64(rows)*0.95
	blank = blank || (inside && float64(best) >= float64(width*rows)*0.15)
	return fmt.Sprintf("%x", md5.Sum(data)), blank, nil
}
