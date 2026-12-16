package speech

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"math"
	"net"
	"os"
	"time"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/oggopus"
	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/providercfg"
)

// Сроки облачного разбора одной записи.
//
// Решение владельца 16.12: узел провайдера перестал отвечать, запрос
// висел минутами, а плашка оставалась в «обработке». Теперь связь даётся десятью
// секундами, а весь разбор — тридцатью. Длинную запись не обрываем: после трёх
// минут за каждую лишнюю минуту звука добавляется десять секунд. Ожидание
// 429/Retry-After живёт внутри того же срока, а не рядом с ним.
//
// Не путать с dictationWait (speech/dictation.go): это локальная служба, а не
// облако, и её десять минут здесь не трогаются.
const (
	// CloudWaitBase — срок на весь разбор короткой записи.
	CloudWaitBase = 30 * time.Second
	// CloudLongAfter — длина, после которой срок начинает расти.
	CloudLongAfter = 3 * time.Minute
	// CloudExtraPerMinute — прибавка за каждую начатую лишнюю минуту звука.
	CloudExtraPerMinute = 10 * time.Second
)

// CloudWait — срок разбора, который берут новые облачные каналы. В проверках
// подставляется малым, чтобы не ждать настоящие полминуты на отказ.
var CloudWait = CloudWaitBase

// CloudExtraWait — прибавка за лишнюю минуту. Подставляется малой вместе с
// CloudWait: длинный звук в проверке не должен ждать настоящие минуты.
var CloudExtraWait = CloudExtraPerMinute

// ConnectLimit — срок установления связи в ошибках распознавания. Источник
// один и тот же и для клиента, и для слов отказа (providercfg).
func ConnectLimit() time.Duration {
	if providercfg.ConnectWait > 0 {
		return providercfg.ConnectWait
	}
	return providercfg.RecognitionConnectTimeout
}

// WaitForAudio — срок разбора звука size байт с сроком по умолчанию base.
//
// Длительность берётся из заголовка: WAV даёт число байт на секунду, Ogg/Opus —
// последний granule. Разбирать звук целиком ради срока не надо: это работа
// сервиса, а не плашки. Формат, длину которого мы не знаем, не урезаем — он
// получает срок по умолчанию.
func WaitForAudio(body []byte, base time.Duration) time.Duration {
	if base <= 0 {
		base = CloudWait
	}
	if base <= 0 {
		base = CloudWaitBase
	}
	seconds := audioSecondsOf(body)
	if seconds <= CloudLongAfter {
		return base
	}
	extra := int64(math.Ceil((seconds - CloudLongAfter).Minutes()))
	return base + time.Duration(extra)*CloudExtraWait
}

// WaitForPath — то же для записи на диске. Ошибку чтения не маскируем под
// «короткую запись»: срок останется базовым, а сам файл разбор всё равно
// открывает и сообщит об ошибке.
func WaitForPath(path string, base time.Duration) time.Duration {
	body, err := os.ReadFile(path)
	if err != nil {
		return base
	}
	return WaitForAudio(body, base)
}

// audioSecondsOf — длительность по заголовку знакомых форматов; ноль — длительность
// в неизвестном формате не определена.
func audioSecondsOf(body []byte) time.Duration {
	if seconds, ok := wavSecondsOf(body); ok {
		return seconds
	}
	if len(body) >= 4 && string(body[:4]) == "OggS" {
		if info, err := oggopus.Inspect(body); err == nil {
			return time.Duration(info.Seconds() * float64(time.Second))
		}
	}
	return 0
}

// wavSecondsOf — длительность WAV по размеру блока данных и частоте из fmt.
// Заголовок может быть недописан: берём то, что есть, как и WavToPCM.
func wavSecondsOf(data []byte) (time.Duration, bool) {
	if len(data) < 12 || string(data[:4]) != "RIFF" || string(data[8:12]) != "WAVE" {
		return 0, false
	}
	var channels, bits uint16
	var rate, byteRate uint32
	var payload uint32
	for at := 12; at+8 <= len(data); {
		id := string(data[at : at+4])
		size := int(binary.LittleEndian.Uint32(data[at+4:]))
		body := at + 8
		if body+size > len(data) {
			size = len(data) - body
		}
		switch id {
		case "fmt ":
			if size < 16 {
				return 0, false
			}
			channels = binary.LittleEndian.Uint16(data[body+2:])
			rate = binary.LittleEndian.Uint32(data[body+4:])
			byteRate = binary.LittleEndian.Uint32(data[body+8:])
			bits = binary.LittleEndian.Uint16(data[body+14:])
		case "data":
			payload = uint32(size)
		}
		at = body + size
		if size%2 == 1 {
			at++
		}
	}
	if byteRate == 0 && rate != 0 && channels != 0 && bits != 0 {
		byteRate = rate * uint32(channels) * uint32(bits/8)
	}
	if byteRate == 0 || channels == 0 {
		return 0, false
	}
	return time.Duration(float64(payload) / float64(byteRate) * float64(time.Second)), true
}

// ── слова отказа по срокам ─────────────────────────────────────────────────

// connectFailure — связь не установилась: refuse, DNS, таймаут dial или TLS.
// Тип отдельный, чтобы срок ответа не выдавать за отсутствие сети: человеку
// чинить надо разное.
type connectFailure struct {
	limit time.Duration
	err   error
}

func (e *connectFailure) Error() string {
	return "нет связи с сервисом за " + formatLimit(e.limit)
}

func (e *connectFailure) Unwrap() error { return e.err }

// responseTimeout — соединение было, а ответа за срок не пришло.
type responseTimeout struct {
	limit time.Duration
	err   error
}

func (e *responseTimeout) Error() string {
	return "сервис не ответил за " + formatLimit(e.limit)
}

func (e *responseTimeout) Unwrap() error { return e.err }

// formatLimit — срок в секундах, как его читает человек: «10 с», а не «10s».
func formatLimit(limit time.Duration) string {
	if limit <= 0 {
		limit = CloudWait
	}
	if limit%time.Second == 0 {
		return fmt.Sprintf("%d с", int64(limit/time.Second))
	}
	return limit.String()
}

// TimeoutReason — понятные слова для истории и плашки по нашему сроку.
// ok=false — ошибка не про срок, и вызывающий объясняет её как раньше.
func TimeoutReason(err error) (short, full string, ok bool) {
	var connect *connectFailure
	if errors.As(err, &connect) {
		words := connect.Error()
		return words, words + ". Запись сохранена и будет повторена.", true
	}
	var slow *responseTimeout
	if errors.As(err, &slow) {
		words := slow.Error()
		return words, words + ". Запись сохранена и будет повторена.", true
	}
	return "", "", false
}

// wrapTimeout — прикладывает к отказу его вид: до связи или после.
// disconnected правда, если соединение так и не установилось.
func wrapTimeout(err error, disconnected bool, wait time.Duration) error {
	if err == nil {
		return nil
	}
	if disconnected {
		return &connectFailure{limit: ConnectLimit(), err: err}
	}
	if isDeadline(err) {
		return &responseTimeout{limit: wait, err: err}
	}
	return err
}

// isDeadline — сработал ли срок ответа (живой ли это таймаут).
func isDeadline(err error) bool {
	return errors.Is(err, context.DeadlineExceeded) || errors.Is(err, os.ErrDeadlineExceeded) || isNetTimeout(err)
}

// isNetTimeout — сетевой таймаут из net.Error, который ядро тоже относит к сроку.
func isNetTimeout(err error) bool {
	var timeout net.Error
	return errors.As(err, &timeout) && timeout.Timeout()
}
