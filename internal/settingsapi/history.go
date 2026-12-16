// История диктовки для окна: что сказано, что распознано и что можно повторить.
//
// Читается тот же history.json, который пишет служба: второго списка нет и быть
// не должно. Неудачный разбор остаётся в истории строкой со статусом «не
// распознано» и звуком — его видно, его можно послушать и разобрать ещё раз.
package settingsapi

import (
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/appdirs"
	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/dicthistory"
)

// HistoryView — одна строка истории, как её показывает окно.
type HistoryView struct {
	At     string `json:"at"`
	When   string `json:"when"`
	Length string `json:"length"`
	Text   string `json:"text"`
	// Status — «распознано», «не распознано» или «восстановлено».
	Status string `json:"status"`
	// Audio — звук строки. Пусто — слушать нечего: фраза уже распознана.
	Audio string `json:"audio"`
	// CanRetry — у строки есть звук и нет текста: её можно разобрать ещё раз.
	CanRetry bool `json:"can_retry"`
}

// History — история диктовки, свежие впереди.
//
// Чтение — в dicthistory: тот же history.json читает и ядро телефона, и второе
// чтение здесь значило бы две копии разбора файла.
func History(limit int) ([]HistoryView, error) {
	entries, err := dicthistory.Read(filepath.Join(appdirs.SettingsDir(), "history.json"), limit)
	if err != nil {
		return nil, err
	}
	shown := make([]HistoryView, 0, len(entries))
	for _, entry := range entries {
		shown = append(shown, showHistory(entry))
	}
	return shown, nil
}

func showHistory(entry dicthistory.Entry) HistoryView {
	status := "распознано"
	switch entry.Destination {
	case "failed":
		status = "не распознано"
	case "restored":
		status = "восстановлено"
	}
	// Автостоп — остановка по тишине, а не распознавание: без текста строка
	// не «распознано» и не ошибка, а пояснение, почему запись кончилась.
	if entry.Status == "autostop" {
		status = "остановлено: нет голоса"
	}
	text := strings.TrimSpace(entry.Text)
	// Пустой текст со звуком — это и есть нераспознанная фраза: старые записи
	// могли получить статус ещё до появления признака failed.
	canRetry := text == "" && entry.Audio != "" && fileExists(entry.Audio)
	if text == "" && entry.Audio != "" {
		status = "не распознано"
	}
	return HistoryView{
		At:       entry.At.Format("02.01.2006 15:04"),
		When:     ago(entry.At),
		Length:   length(entry.Seconds),
		Text:     text,
		Status:   status,
		Audio:    entry.Audio,
		CanRetry: canRetry,
	}
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}

// RetryHistory просит службу разобрать сохранённую запись ещё раз.
//
// Разбор идёт в службе: у неё ключи, модель и буфер обмена. Окно только просит и
// перечитывает историю — само оно ничего не распознаёт и не вставляет, иначе
// правила разбора разошлись бы между двумя программами.
func RetryHistory(audio string) error {
	if strings.TrimSpace(audio) == "" {
		return fmt.Errorf("у записи нет звука")
	}
	return retry(audio)
}

// retry — кто умеет повторить разбор.
//
// Разбор идёт в службе диктовки: у неё ключи, модель и буфер обмена. Но служба
// живёт только на Windows, а окно настроек одно на все системы. Поэтому окно не
// зовёт её само: умение кладёт владелец службы (localdict при сборке программы),
// а неположенное отвечает словами — кнопка «Отправить ещё раз» должна сказать,
// что за неё некому взяться, а не промолчать.
//
// retryDefault — пустышка по умолчанию: по ней RetryInstalled отличает
// «никто не связал» от «связали, а повторить всё равно не вышло».
var retryDefault = func(string) error {
	return fmt.Errorf("повтор разбора на этой системе делает ядро телефона, а не служба Windows")
}

var retry = retryDefault

// SetRetry — служба говорит, как повторить разбор (localdict.AdaptStartup).
func SetRetry(how func(string) error) {
	if how != nil {
		retry = how
	}
}

// RetryInstalled — повтор разбора кто-то умеет, а не пустышка по умолчанию.
// Признак «программа связала ядро со службой»; окно о нём не спрашивает.
func RetryInstalled() bool {
	return reflect.ValueOf(retry).Pointer() != reflect.ValueOf(retryDefault).Pointer()
}
