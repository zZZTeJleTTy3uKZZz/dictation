// Package dicthistory — строка истории диктовки: поля, пределы и чтение того,
// что записала служба.
//
// ЗАЧЕМ ОТДЕЛЬНО ОТ localdict. История — не часть службы: тот же history.json
// читает окно (settingsapi) и прочтёт ядро телефона, где службы нет вовсе.
// Пока тип строки жил в localdict, чтение истории тянуло за собой службу,
// микрофон и opus, которых на телефоне не бывает. Здесь — только то, что не
// зависит от системы.
package dicthistory

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// Пределы. Один предел на всех: прежде одно место резало до двухсот, другое до
// ста, и история выходила разной длины в зависимости от того, кто её записал.
const (
	// RecordingLimit — сколько файлов сессий хранится. Новые остаются: звук —
	// то, из-за чего неудачный разбор можно повторить.
	RecordingLimit = 200
	// HistoryLimit — сколько строк истории.
	HistoryLimit = 100
)

// Статусы строки истории — один набор на всю службу.
//
// retrying — ждёт автоповтора (его время в NextRetryAt), transcribing — разбор
// идёт прямо сейчас, error — не вышло (причина в Error), done — обычная запись,
// autostop — запись остановлена сама: пять минут без голоса. autostop с текстом —
// обычная запись, которую остановила тишина; без текста это не ошибка, и причина
// в Error только объясняет остановку.
const (
	StatusDone         = "done"
	StatusError        = "error"
	StatusTranscribing = "transcribing"
	StatusRetrying     = "retrying"
	StatusAutostop     = "autostop"
)

// Entry — одна запись истории.
//
// ПОЛЯ ДОБАВЛЯЛИСЬ, А НЕ ЗАМЕНЯЛИСЬ. Старые history.json читаются как есть:
// пустой id заполняется датой, пустой status — словом done (Normalize). Иначе
// история, записанная прежней версией, показалась бы окну сломанной.
type Entry struct {
	// ID — устойчивое имя записи: имя файла сессии без расширения
	// (20261111-193914). По нему окно просит удалить или расшифровать заново.
	ID          string    `json:"id"`
	At          time.Time `json:"at"`
	Text        string    `json:"text"`
	Seconds     float64   `json:"seconds"`
	Destination string    `json:"destination"`
	Audio       string    `json:"audio,omitempty"`
	// Status — done, error, transcribing, retrying или autostop. Поля с
	// omitempty: старые history.json обходятся без них, а у обычной удачной
	// записи лишнего мусора нет.
	Status string `json:"status,omitempty"`
	// Attempts — сколько автопопыток уже израсходовано.
	Attempts int `json:"attempts,omitempty"`
	// NextRetryAt — когда пробовать снова. Пусто — не запланировано.
	NextRetryAt time.Time `json:"next_retry_at,omitempty"`
	// Error — почему не вышло, коротко и по-русски: строка видна человеку.
	Error string `json:"error,omitempty"`
	// Recovered — запись восстановлена после сбоя, а не кончилась как обычно.
	Recovered bool `json:"recovered"`
}

// MakeID — устойчивое имя записи по файлу звука: имя файла без расширения.
// Оно же имя сессии в журнале (20261111-193914), поэтому запись, звук и журнал
// находят друг друга.
func MakeID(audio string, at time.Time) string {
	if audio != "" {
		return strings.TrimSuffix(filepath.Base(audio), filepath.Ext(audio))
	}
	return at.Format("20060102-150405")
}

// Normalize приводит записи, написанные прежними версиями, к нынешнему виду.
//
// Статусы старых веток тоже читаются: unsent (ждала повтора) становится
// retrying, failed — error. Оборванный разбор (transcribing) разбирает
// восстановление службы: ему нужен выбранный способ распознавания.
func Normalize(history []Entry) []Entry {
	for index := range history {
		entry := &history[index]
		switch entry.Status {
		case "":
			entry.Status = StatusDone
		case "unsent":
			entry.Status = StatusRetrying
			if entry.NextRetryAt.IsZero() {
				entry.NextRetryAt = time.Now()
			}
		case "failed":
			entry.Status = StatusError
			entry.NextRetryAt = time.Time{}
			if entry.Error == "" {
				entry.Error = "фраза не распознана"
			}
		}
		if entry.ID == "" {
			if entry.At.IsZero() {
				entry.ID = fmt.Sprintf("entry-%d", index)
			} else {
				entry.ID = entry.At.Format("20060102-150405")
			}
		}
		// Прежнее восстановление помечало себя только destination: поле
		// recovered появилось позже, и старые записи надо прочитать так же.
		if entry.Destination == "restored" {
			entry.Recovered = true
		}
		if entry.Seconds < 0 {
			entry.Seconds = 0
		}
	}
	return history
}

// Trim режет историю пределом. Новые записи впереди, и остаются они.
func Trim(history []Entry) []Entry {
	if len(history) <= HistoryLimit {
		return history
	}
	return history[:HistoryLimit]
}

// Read — история из файла службы. Нет файла — пустая история, а не ошибка:
// первая диктовка держит окно открытым и без записи.
func Read(path string, limit int) ([]Entry, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return []Entry{}, nil
		}
		return nil, err
	}
	var entries []Entry
	if err := json.Unmarshal(raw, &entries); err != nil {
		return nil, fmt.Errorf("история диктовки не читается: %w", err)
	}
	if limit > 0 && len(entries) > limit {
		entries = entries[:limit]
	}
	return entries, nil
}
