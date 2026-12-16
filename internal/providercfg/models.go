// Список моделей провайдера: чем можно распознавать по этому адресу.
//
// ЗАЧЕМ. Человек вписывает модель руками, и опечатка или модель, не выданная
// его ключу, всплывают не в окне, а посреди диктовки: роутер отвечает 403
// gate_forbidden, и фраза уходит в историю нераспознанной (Atlas #8539). Список
// моделей сервиса — единственный источник правды о том, что ключу разрешено:
// GET <адрес>/models отвечает тому же ключу, что и распознавание.
//
// ГДЕ ЭТО СТОИТ. Рядом с проверкой ключа и словарём причин: там же живёт
// разбор отказов, транспорт с прокси и вид итога для окна. Модели нужны обоим
// интерфейсам — службе Windows и ядру телефона, — поэтому правило одно.
//
// ЧЕГО ЗДЕСЬ НЕТ. Отказа из-за списка не бывает: сервис без /models, чужая
// форма ответа, отказ по ключу — это «предложить нечего», и ручной ввод
// остаётся. Список — подсказка, а не условие работы окна.
package providercfg

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/zZZTeJleTTy3uKZZz/dictation/third_party/speech/conn"
)

const (
	// modelListWait — сколько ждём список моделей. Это подсказка в окне, а не
	// работа человека: дольше ждать незачем, ручной ввод никуда не денется.
	modelListWait = 12 * time.Second
	// modelListLimit — предел ответа списка: списки бывают длинными, мегабайтами
	// не бывают. Больше — это не список, а недоразумение.
	modelListLimit = 1 << 20
)

// Models — что сервис по адресу предлагает распознаванию.
type Models struct {
	// Address — адрес, у которого спрашивали (хвост /audio/transcriptions
	// отрезан). Нужен окну: человек правит адрес, и список относится к тому
	// адресу, с которым его просили.
	Address string `json:"address"`
	// Recognizers — модели распознавания, как их назвал сервис.
	Recognizers []string `json:"recognizers"`
	// Others — остальные модели списка (чат, озвучка, зрение): их не
	// предлагают, но и не прячут — человек может вписать любую.
	Others []string `json:"others"`
	// Unfiltered — сервис назвал модели, но ни одна не похожа на модель
	// распознавания. Тогда окно показывает весь список: лучше выбор среди
	// чатовых, чем пустое поле у сервиса, который называет модели иначе.
	Unfiltered bool `json:"unfiltered"`
	// Note — что сказать человеку, когда предложить нечего. Пусто — есть что.
	Note string `json:"note,omitempty"`
}

// Count — сколько моделей предлагается.
func (m Models) Count() int {
	if m.Unfiltered {
		return len(m.Others)
	}
	return len(m.Recognizers)
}

// listRefusal — сервис отказал на запрос списка. Код ответа нужен, чтобы назвать
// вид отказа словами словаря (KindOfCode); тело наружу не идёт.
type listRefusal struct {
	status int
}

func (r *listRefusal) Error() string {
	return "сервис отказал в списке моделей (" + strconv.Itoa(r.status) + ")"
}

// ModelList — спросить у сервиса по адресу, какие модели тот предлагает.
//
// key — ключ того же адреса (у чужого сервиса он свой: имя ключа берётся по
// узлу адреса, как и у распознавания). proxy — строка выхода из окна проверки.
// Ответ без ошибки и с пустым Count — сервис ответил, но предложить нечего;
// Note говорит почему. Ошибка — когда списка нет вовсе (негодный адрес, прокси,
// сеть, отказ сервиса), и окно оставляет ручной ввод.
func ModelList(ctx context.Context, address, key, proxy string) (Models, error) {
	base, err := ModelListURL(address)
	if err != nil {
		return Models{}, err
	}
	ask, cancel := context.WithTimeout(ctx, modelListWait)
	defer cancel()
	// Тот же клиент ядра, что у проверки: строка выхода окна уже собрана из
	// адреса, имени и пароля.
	transport, err := conn.NewTransport(strings.TrimSpace(proxy))
	if err != nil {
		return Models{}, errors.New("адрес прокси не разобран")
	}
	req, err := http.NewRequestWithContext(ask, http.MethodGet, base, nil)
	if err != nil {
		return Models{}, errors.New("адрес списка моделей не собран")
	}
	req.Header.Set("Accept", "application/json")
	if key = strings.TrimSpace(key); key != "" {
		req.Header.Set("Authorization", "Bearer "+key)
	}
	resp, err := (&http.Client{Timeout: modelListWait, Transport: transport}).Do(req)
	if err != nil {
		if ask.Err() != nil {
			return Models{}, errors.New("сервис не ответил вовремя")
		}
		return Models{}, errors.New("список моделей получить не удалось")
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, modelListLimit))
	if err != nil {
		return Models{}, errors.New("ответ со списком оборвался")
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return Models{}, &listRefusal{status: resp.StatusCode}
	}
	recognizers, others, err := parseModelList(raw)
	if err != nil {
		return Models{}, errors.New("сервис ответил списком, которого не понять")
	}
	// Address — адрес API, с которого спрашивали, а не путь списка: окно
	// сверяет его с полем адреса, и хвост /models там был бы чужой.
	return sortedModels(Models{
		Address:     strings.TrimSuffix(base, "/models"),
		Recognizers: recognizers,
		Others:      others,
	}), nil
}

// NoteOf — слова о том, почему предлагать нечего.
//
// Окно рисует то, что оно знает: путь /models, вид отказа и просьбу вписать
// модель руками. Здесь — только почему список пуст, чтобы одна и та же фраза
// не разошлась между службой Windows и ядром телефона.
func NoteOf(err error) string {
	if err == nil {
		return ""
	}
	var refused *listRefusal
	if errors.As(err, &refused) {
		if note := ModelNoteForStatus(refused.status); note != "" {
			return note
		}
		// Прочий отказ сервиса (400, 422) — слова ядра по коду ответа.
		return "Список моделей не пришёл (" + strconv.Itoa(refused.status) + ")."
	}
	// До сервиса не дошли или адрес не тот: слово в причине — из ошибки, оно
	// уже наше (строка без тела ответа и без ключа).
	text := strings.TrimSpace(err.Error())
	if text == "" || strings.HasPrefix(text, "сервис отказал") {
		text = "Список моделей получить не удалось."
	}
	if !strings.HasSuffix(text, ".") {
		text += "."
	}
	return text
}

// ModelListURL — адрес списка моделей из адреса API.
//
// Хвост /audio/transcriptions отрезается: он принадлежит разбору записи, а не
// списку. Пустой адрес и адрес без http(s) — ошибка: спрашивать не у кого.
func ModelListURL(address string) (string, error) {
	base := strings.TrimSpace(address)
	if base == "" {
		return "", errors.New("не вписан адрес сервиса")
	}
	// Адрес приводит ядро (conn.NormalizeBaseURL): та же запись, что у
	// распознавания, — хвост /audio/transcriptions отрезан, без него. Проверка
	// Provider.Normalize здесь не годится: она требует и модель, а списку
	// моделей нужен только адрес.
	if _, err := conn.NormalizeBaseURL(base); err != nil {
		return "", errors.New("адрес сервиса не разобран: нужен http или https")
	}
	base = strings.TrimRight(strings.TrimSuffix(strings.TrimRight(base, "/"), "/audio/transcriptions"), "/")
	return base + "/models", nil
}

// parseModelList — имена моделей из ответа GET /models.
//
// Форма OpenAI: {"data":[{"id":"whisper-large-v3"},…]}; подражатели отдают
// голый список строк или {"models":[…]} — их тоже понимаем, потому что «свой
// провайдер» это не только OpenAI.
func parseModelList(raw []byte) (recognizers, others []string, err error) {
	var payload struct {
		Data   []json.RawMessage `json:"data"`
		Models []json.RawMessage `json:"models"`
	}
	var entries []json.RawMessage
	if err := json.Unmarshal(raw, &payload); err == nil {
		entries = payload.Data
		if len(entries) == 0 {
			entries = payload.Models
		}
	} else if jsonUnmarshal(raw, &entries) != nil {
		return nil, nil, errors.New("список не разобран")
	}
	seen := map[string]bool{}
	for _, entry := range entries {
		var id string
		if jsonUnmarshal(entry, &id) != nil {
			var model struct {
				ID string `json:"id"`
			}
			if jsonUnmarshal(entry, &model) != nil {
				continue
			}
			id = model.ID
		}
		id = strings.TrimSpace(id)
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		if IsRecognitionModel(id) {
			recognizers = append(recognizers, id)
		} else {
			others = append(others, id)
		}
	}
	return recognizers, others, nil
}

// sortedModels — устойчивый порядок и «фильтровать нечего».
//
// Сервис называет модели как попало, а окну нужен порядок, за которым выбор
// не надо перечитывать: сначала turbo (быстрый и дешёвый — то, что советуют),
// потом large, потом остальные whisper, затем прочее.
func sortedModels(found Models) Models {
	if len(found.Recognizers) == 0 && len(found.Others) > 0 {
		found.Unfiltered = true
	}
	sort.SliceStable(found.Recognizers, func(i, j int) bool {
		a, b := strings.ToLower(found.Recognizers[i]), strings.ToLower(found.Recognizers[j])
		return modelRank(a) < modelRank(b) || (modelRank(a) == modelRank(b) && a < b)
	})
	sort.SliceStable(found.Others, func(i, j int) bool {
		return strings.ToLower(found.Others[i]) < strings.ToLower(found.Others[j])
	})
	if found.Count() == 0 {
		found.Note = "Сервис не назвал ни одной модели: впишите модель вручную."
	}
	return found
}

// modelRank — вес модели распознавания для порядка.
func modelRank(name string) int {
	switch {
	case strings.Contains(name, "turbo"):
		return 0
	case strings.Contains(name, "large"):
		return 1
	case strings.Contains(name, "whisper"):
		return 2
	default:
		return 3
	}
}

// recognitionWords — слова, которыми сервисы называют модели распознавания:
// whisper (OpenAI, Groq, роутеры), transcribe (gpt-4o-transcribe), stt (любой
// «speech to text»), gigaam и vosk (наши местные), wav2vec (подражатели
// HuggingFace), asr, dictation.
var recognitionWords = []string{
	"whisper", "transcribe", "stt", "speech-to-text", "speech_to_text",
	"asr", "gigaam", "vosk", "wav2vec", "turbo", "dictation",
}

// IsRecognitionModel — похожа ли модель на модель распознавания речи.
//
// Правило по словам, а не по полному списку: списков у провайдеров много, и
// они меняются без нас. «llama-3.3-70b» и «whisper-large-v3-turbo» различаются
// словами, а не порядком в ответе.
func IsRecognitionModel(name string) bool {
	lower := strings.ToLower(strings.TrimSpace(name))
	if lower == "" {
		return false
	}
	for _, word := range recognitionWords {
		if strings.Contains(lower, word) {
			return true
		}
	}
	return false
}
