//go:build windows

package speech

import (
	"errors"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/opusrec"
)

// Звук нашими декодерами — только под Windows (Atlas #8550).
//
// Opus в ядре разворачивает opusenc, а он на CGO; у телефона и у задания
// «мобильные пакеты» (CGO_ENABLED=0) такой сборки нет. Поэтому Opus и WAV
// разбираются здесь, а переносимый speech лишь выбирает: наш декодер под
// Windows, иначе — ffmpeg (pcmaudio.go). Второй реализации Opus нет: это тот
// же opusrec, которым читается запись разговора.

// decodeLocal — звук теми декодерами, что уже есть в ядре. known=false — формат
// не знаком, и решать придётся ffmpeg.
func decodeLocal(data []byte) (pcm []byte, known bool, err error) {
	if len(data) < 12 {
		return nil, true, errors.New("запись короче заголовка")
	}
	switch {
	case string(data[0:4]) == "OggS":
		pcm, err := opusrec.DecodeBody(data)
		return pcm, true, err
	case string(data[0:4]) == "RIFF" && string(data[8:12]) == "WAVE":
		pcm, err := WavToPCM(data)
		return pcm, true, err
	}
	return nil, false, nil
}
