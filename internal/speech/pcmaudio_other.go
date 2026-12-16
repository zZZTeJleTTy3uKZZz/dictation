//go:build !windows

package speech

import (
	"errors"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/aacrecover"
)

// decodeLocal под системами без CGO (Linux, телефон) наших декодеров не
// заводит: Opus в ядре — это opusenc на CGO (см. pcmaudio_windows.go). Звук
// разбирает ffmpeg, если он есть; нет — «не посчитать», и такая запись уходит в
// сервис как раньше, а не выдаётся за тишину.
//
// Формат называется, только когда декодера нет вовсе: тогда причина видна в
// журнале, и «страховка не сработала» не путается с «её нет». Когда ffmpeg
// есть, unknown=false: зовёт его DecodePCM, а здесь второй раз не решается.
func decodeLocal(data []byte) (pcm []byte, known bool, err error) {
	if len(data) >= 12 && string(data[0:4]) == "RIFF" && string(data[8:12]) == "WAVE" &&
		decoder.program == "" {
		// ffmpeg есть — он и разберёт; нет — причина называть нечего, и запись
		// уходит в сервис как раньше (блок ниже).
		if _, err := aacrecover.FindFFmpeg(); err != nil {
			return nil, true, errors.New("wav: своего декодера в этой сборке нет, а ffmpeg не найден")
		}
	}
	return nil, false, nil
}
