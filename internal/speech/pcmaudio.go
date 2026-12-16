package speech

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/aacrecover"
	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/dictsegment"
	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/hidden"
)

// Что слышит сервис: тишину не отправляем (Atlas #8550).
//
// ДО ОТПРАВКИ. Whisper на тишине не молчит, а выдумывает: на эмуляторе телефона
// тихий микрофон вернулся словом «Продолжение следует...», и телефон вставил его
// в поле. Список известных фраз (dictsegment.WhisperHallucination) ловит то, что
// уже случалось, — а фраз, которые выдумает следующая запись, в нём нет. Поэтому
// звук смотрят ДО запроса: запись без речи в сервис не уходит вовсе. И вернее, и
// дешевле — неразобранный запрос не оплачивается.

// errSilent — причина пустого итога: записи нечего распознавать. Одна на все
// платформы: Android показывает её пилюлей («Тишина — нечего вставить»), Windows
// пишет ею строку истории.
var errSilent = errors.New("Тишина — нечего вставить")

// SilenceReason — та же причина словами: её и узнаёт телефон (плагин, договор
// держит проверка TestПричинаТишиныОднаСТелефоном).
func SilenceReason() string { return errSilent.Error() }

// IsSilent сообщает, что отказ (в том числе обёрнутый через %w) — это тишина, а
// не поломка: человек ничего не сказал.
//
// Спрашивают по этой причине, а не по коду ответа: кода у тишины нет, сервис и
// не отвечал. Плагин телефона по ней решает, что вставлять нечего и копировать
// нечего.
func IsSilent(err error) bool { return errors.Is(err, errSilent) }

// ErrSilent — та же ошибка для тех, кто внутри ядра: их отказ отличается от
// отказа сервиса и от пустого ответа.
var ErrSilent = errSilent

// SilenceJudgment — можно ли отправлять звук в сервис.
//
// Silent — нечего распознавать: громкость записи ниже порога тишины
// (dictsegment). Запись, громкость которой не посчитать, Silent не бывает:
// страховка не должна лишать человека диктовки, и такую отправляем как раньше
// (почему не посчитали — Undecoded, для журнала).
//
// Level — громкость записи (RMS, 0…1) для журнала: по ней следующий случай
// сравнивают с этим.
type SilenceJudgment struct {
	Silent    bool
	Level     float64
	Undecoded string
}

// CheckSilence решает, отправлять ли звук в сервис: читает файл, приводит его к
// PCM и смотрит громкость.
func CheckSilence(path string) SilenceJudgment {
	pcm, err := DecodePCM(path)
	if err != nil {
		return SilenceJudgment{Undecoded: err.Error()}
	}
	return judge(pcm)
}

// CheckSilenceBody — то же для звука, пришедшего телом запроса.
func CheckSilenceBody(body []byte) SilenceJudgment {
	pcm, err := DecodePCMBody(body)
	if err != nil {
		return SilenceJudgment{Undecoded: err.Error()}
	}
	return judge(pcm)
}

// judge — громкость звука одним решением и одним местом.
func judge(pcm []byte) SilenceJudgment {
	return SilenceJudgment{Silent: !dictsegment.HasSpeechInPCM(pcm), Level: dictsegment.PCMLevel(pcm)}
}

// DecodePCM — звук файла в PCM 16 бит, моно, 16 кГц: то, из чего считается
// громкость.
//
// НОВЫХ ДЕКОДЕРОВ НЕТ. Opus разворачивает opusrec (им читается запись
// разговора), WAV — разбор по заголовку. Оба живут в сборке под Windows: декодер
// Opus — это CGO, которого у телефона и у заданий «мобильные пакеты» нет
// (opusenc, opusrec). На других системах и незнакомый формат звук отдаёт
// ffmpeg, если он есть; нет — не посчитать, а не посчитать не значит «тишина».
// Сжатая запись диктовки (`.m4a`, AAC) на всех системах идёт через ffmpeg: он
// программе и так нужен для встреч, а AAC в ядре есть только как
// восстановление оборванного файла (aacrecover), и на каждый целый m4a это был
// бы перебор.
func DecodePCM(path string) ([]byte, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("открыть запись: %w", err)
	}
	if pcm, known, err := decodeLocal(data); known {
		return pcm, err
	}
	return decodeThrough(path)
}

// ffmpegProgram — какой программой разбирать звук: настоящим ffmpeg, а в
// проверках — подставным (decoder). Пустая строка — разбирать нечем.
func ffmpegProgram() string {
	if decoder.program != "" {
		return decoder.program
	}
	found, err := aacrecover.FindFFmpeg()
	if err != nil {
		return ""
	}
	return found
}

// decoderArgs — доводы разбора. У настоящего ffmpeg — обычные; у подставной
// программы в проверках — её доводы, и место файла в них: первым доводом идёт
// путь к файлу, дальше — всё, что у ffmpeg идёт после него.
func decoderArgs(where string) []string {
	if decoder.program == "" || decoder.run != nil {
		return []string{"-nostdin", "-v", "error", "-i", where,
			"-f", "s16le", "-ac", "1", "-ar", fmt.Sprint(dictsegment.Rate), "pipe:1"}
	}
	args := append([]string{where}, decoder.args...)
	return append(args, "-f", "s16le", "-ac", "1", "-ar", fmt.Sprint(dictsegment.Rate), "pipe:1")
}

// decoder — чем разбирать звук в проверках: программа и её доводы, либо свой
// разбор (run). Пусто — настоящий ffmpeg (ffmpegProgram), который ищется как у
// aacrecover.
var decoder struct {
	program string
	args    []string
	run     func(where string) ([]byte, error)
}

// DecodePCMBody — то же для звука, пришедшего телом запроса. Формат, которого
// ядро не знает, пишется во временный файл: ffmpeg читает из памяти плохо
// (для него это «pipe:0» без имени формата), а запись диктовки — сотни
// килобайт.
func DecodePCMBody(body []byte) ([]byte, error) {
	if pcm, known, err := decodeLocal(body); known {
		return pcm, err
	}
	file, err := os.CreateTemp("", "dictation-*.audio")
	if err != nil {
		return nil, fmt.Errorf("громкость: временный файл не завести: %w", err)
	}
	defer func() { _ = os.Remove(file.Name()) }()
	if _, err := file.Write(body); err != nil {
		_ = file.Close()
		return nil, fmt.Errorf("громкость: запись не писать: %w", err)
	}
	_ = file.Close()
	return decodeThrough(file.Name())
}

// decodeThrough — звук целиком через ffmpeg: PCM 16 бит, моно, 16 кГц.
//
// Программа ищется так же, как у aacrecover: рядом с программой, потом в PATH
// (ffmpegProgram). Отдельная функция ради проверок: они подставляют сюда себя
// вместо ffmpeg, и тогда оценка звука проверяется одинаково на всех системах,
// без чужих программ на машине. Команда — через hidden: консоль посреди
// диктовки не должна мигать. Чужая программа отвечает за секунды, но зависнуть
// может: срок есть, и по нему причина «не посчитать», а не отказ разбора.
func decodeThrough(where string) ([]byte, error) {
	if decoder.run != nil {
		return decoder.run(where)
	}
	program := ffmpegProgram()
	if program == "" {
		return nil, errors.New("ffmpeg на этой машине не найден")
	}
	ctx, cancel := context.WithTimeout(context.Background(), ffmpegWait)
	defer cancel()
	command := hidden.CommandContext(ctx, program, decoderArgs(where)...)
	var pcm, diagnostics bytes.Buffer
	command.Stdout, command.Stderr = &pcm, &diagnostics
	if err := command.Run(); err != nil && pcm.Len() == 0 {
		if ctx.Err() != nil {
			return nil, fmt.Errorf("ffmpeg не ответил за %s", ffmpegWait)
		}
		return nil, fmt.Errorf("ffmpeg отказал: %s", diagnostics.String())
	}
	if pcm.Len() == 0 {
		return nil, errors.New("в записи нет звука")
	}
	return pcm.Bytes(), nil
}

// firstDiagnostic — первая непустая строка вывода ffmpeg: причина, а не весь
// его рассказ.
func firstDiagnostic(text string) string {
	for _, line := range strings.Split(text, "\n") {
		if trimmed := strings.TrimSpace(line); trimmed != "" {
			return trimmed
		}
	}
	return "причина не названа"
}

// ffmpegWait — сколько ждём звука от ffmpeg. Час разговора разворачивается за
// секунды; срок здесь только против зависшей программы.
const ffmpegWait = 2 * time.Minute
