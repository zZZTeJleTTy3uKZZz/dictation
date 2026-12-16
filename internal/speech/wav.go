package speech

import (
	"encoding/binary"
	"errors"
	"fmt"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/dictsegment"
)

// WavToPCM — звук WAV в PCM 16 бит, моно, 16 кГц (Atlas #8550).
//
// Читается то, что звучно: PCM 16 бит и 16 кГц — запись диктовки Harness.
// Стерео сводится в моно; другая частота не пересчитывается, а называется
// «не тот формат»: пересчёт подменил бы громкость и спектр, а его здесь никто
// не просил. Такой файл отдаётся ffmpeg (см. DecodePCM).
func WavToPCM(data []byte) ([]byte, error) {
	var format, channels, bits uint16
	var rate uint32
	var payload []byte
	for at := 12; at+8 <= len(data); {
		id := string(data[at : at+4])
		size := int(binary.LittleEndian.Uint32(data[at+4:]))
		body := at + 8
		if size < 0 || body+size > len(data) {
			// Последний блок может быть недописан: берём то, что есть.
			size = len(data) - body
		}
		switch id {
		case "fmt ":
			if size < 16 {
				return nil, errors.New("wav: заголовок формата короче 16 байт")
			}
			format = binary.LittleEndian.Uint16(data[body:])
			channels = binary.LittleEndian.Uint16(data[body+2:])
			rate = binary.LittleEndian.Uint32(data[body+4:])
			bits = binary.LittleEndian.Uint16(data[body+14:])
		case "data":
			if payload == nil {
				payload = data[body : body+size]
			}
		}
		at = body + size
		if size%2 == 1 {
			at++
		}
	}
	if payload == nil {
		return nil, errors.New("wav: блока со звуком нет")
	}
	if format != 1 || bits != 16 || channels == 0 {
		return nil, fmt.Errorf("wav: формат %d, %d бит — не тот", format, bits)
	}
	if rate != uint32(dictsegment.Rate) {
		return nil, fmt.Errorf("wav: %d Гц — не 16 кГц", rate)
	}
	if channels == 1 {
		return append([]byte(nil), payload...), nil
	}
	frame := int(channels) * 2
	frames := len(payload) / frame
	mono := make([]byte, frames*2)
	for index := 0; index < frames; index++ {
		sum := 0
		for channel := 0; channel < int(channels); channel++ {
			sum += int(int16(binary.LittleEndian.Uint16(payload[index*frame+channel*2:])))
		}
		binary.LittleEndian.PutUint16(mono[index*2:], uint16(int16(sum/int(channels))))
	}
	return mono, nil
}
