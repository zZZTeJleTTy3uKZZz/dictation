// Package hotkeyparse — правила сочетания клавиш, общие для всех систем.
//
// ЗАЧЕМ ОТДЕЛЬНО ОТ hotkey. Само сочетание слушает только Windows: в нём
// RegisterHotKey и очередь сообщений. А правила у него — что вообще считается
// сочетанием, какие есть подсказки, как оно пишется для человека — от системы не
// зависят, и на Android у окна те же настройки. Держать их в windows-пакете
// значит либо не дать их телефону, либо написать там копию, и копия разойдётся с
// оригиналом на первой же правке.
//
// Пакет нарочно без syscall и без файлов: он собирается под любую систему.
package hotkeyparse

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
)

// Модификаторы. Числа те же, что у Windows (MOD_ALT и прочие): здесь важно,
// что это разные разряды и что набор упорядочен (Ctrl, Alt, Shift, Win).
const (
	modAlt     = 0x0001
	modControl = 0x0002
	modShift   = 0x0004
	modWin     = 0x0008
)

// Combo — сочетание клавиш: модификаторы и одна обычная клавиша.
//
// Клавиша — виртуальный код Windows (VK_*): он же служит именем клавиши, а
// Windows его и регистрирует. Окно на телефоне решает по нему же.
type Combo struct {
	// Mods — набор модификаторов (modControl и прочие).
	Mods uint32
	// Key — код клавиши.
	Key uint32
	// Text — как человек это написал; храним, чтобы показать в настройках ровно
	// то, что он видел.
	Text string
}

// keys — названия клавиш, которые человек может написать в настройках.
var keys = map[string]uint32{
	"space": 0x20, "enter": 0x0D, "tab": 0x09, "escape": 0x1B, "esc": 0x1B,
	"insert": 0x2D, "delete": 0x2E, "home": 0x24, "end": 0x23,
	"pageup": 0x21, "pagedown": 0x22,
	"up": 0x26, "down": 0x28, "left": 0x25, "right": 0x27,
	"backquote": 0xC0, "minus": 0xBD, "plus": 0xBB,
	"bracketleft": 0xDB, "bracketright": 0xDD, "backslash": 0xDC,
	"semicolon": 0xBA, "quote": 0xDE, "comma": 0xBC, "period": 0xBE, "slash": 0xBF,
	"backspace": 0x08, "capslock": 0x14, "printscreen": 0x2C, "scrolllock": 0x91, "pause": 0x13,
	"intlbackslash": 0xE2,
	"numpad0":       0x60, "numpad1": 0x61, "numpad2": 0x62, "numpad3": 0x63, "numpad4": 0x64,
	"numpad5": 0x65, "numpad6": 0x66, "numpad7": 0x67, "numpad8": 0x68, "numpad9": 0x69,
	"numpadmultiply": 0x6A, "numpadadd": 0x6B, "numpadsubtract": 0x6D, "numpaddecimal": 0x6E, "numpaddivide": 0x6F,
}

// names — обратный перевод: код клавиши в человеческое слово.
var names = map[uint32]string{}

func init() {
	// Пишем первое встреченное имя: у «escape» и «esc» один код, а показать
	// человеку надо одно слово, и пусть это будет длинное — оно понятнее.
	best := map[uint32]string{}
	for name, code := range keys {
		if kept, ok := best[code]; !ok || len(name) > len(kept) {
			best[code] = name
		}
	}
	for code, name := range best {
		names[code] = strings.ToUpper(name[:1]) + name[1:]
	}
}

// Parse — разобрать сочетание из настроек.
//
// Пустая строка и мусор — это не повод работать без горячей клавиши молча:
// возвращаем ошибку, а вызывающий ставит значение по умолчанию и говорит об
// этом в журнале.
func Parse(text string) (Combo, error) {
	parts := strings.Split(text, "+")
	made := Combo{}
	for _, raw := range parts {
		part := strings.ToLower(strings.TrimSpace(raw))
		switch part {
		case "":
			continue
		case "ctrl", "control":
			made.Mods |= modControl
		case "alt":
			made.Mods |= modAlt
		case "shift":
			made.Mods |= modShift
		case "win", "meta", "cmd":
			made.Mods |= modWin
		default:
			code, err := keyCode(part)
			if err != nil {
				return Combo{}, err
			}
			if made.Key != 0 {
				return Combo{}, fmt.Errorf("в сочетании две обычные клавиши: %q", text)
			}
			made.Key = code
		}
	}
	if made.Key == 0 {
		return Combo{}, fmt.Errorf("в сочетании нет клавиши: %q", text)
	}
	if made.Mods == 0 {
		// Сочетание без модификатора забрало бы клавишу у всех программ: нажать
		// «D» в текстовом редакторе стало бы невозможно.
		return Combo{}, fmt.Errorf("нужен хотя бы один модификатор: %q", text)
	}
	made.Text = made.String()
	return made, nil
}

// keyCode — код одной клавиши.
func keyCode(part string) (uint32, error) {
	if code, ok := keys[part]; ok {
		return code, nil
	}
	if len(part) == 1 {
		letter := part[0]
		if letter >= 'a' && letter <= 'z' {
			return uint32(letter - 'a' + 'A'), nil
		}
		if letter >= '0' && letter <= '9' {
			return uint32(letter), nil
		}
	}
	if strings.HasPrefix(part, "f") {
		if number, err := strconv.Atoi(part[1:]); err == nil && number >= 1 && number <= 24 {
			return uint32(0x70 + number - 1), nil // VK_F1 = 0x70
		}
	}
	return 0, fmt.Errorf("непонятная клавиша: %q", part)
}

// String — как сочетание выглядит для человека.
//
// Порядок модификаторов всегда один и тот же, как в самой Windows: иначе
// «Shift+Ctrl+D» и «Ctrl+Shift+D» выглядели бы разными настройками.
func (c Combo) String() string {
	var parts []string
	for _, one := range []struct {
		mask uint32
		name string
	}{
		{modControl, "Ctrl"}, {modAlt, "Alt"}, {modShift, "Shift"}, {modWin, "Win"},
	} {
		if c.Mods&one.mask != 0 {
			parts = append(parts, one.name)
		}
	}
	parts = append(parts, KeyName(c.Key))
	return strings.Join(parts, "+")
}

// KeyName — человеческое имя клавиши.
func KeyName(code uint32) string {
	if name, ok := names[code]; ok {
		return name
	}
	switch {
	case code >= 0x70 && code <= 0x87:
		return "F" + strconv.Itoa(int(code-0x70+1))
	case code >= 'A' && code <= 'Z', code >= '0' && code <= '9':
		return string(rune(code))
	}
	return fmt.Sprintf("клавиша %#x", code)
}

// Suggestions — сочетания на выбор в настройках.
//
// Список, а не свободный ввод: человек не должен угадывать, как писать
// «пробел», и не должен выяснять опытным путём, что его сочетание занято.
func Suggestions() []string {
	return []string{
		"Ctrl+Space",
		// Запасное на случай, когда Ctrl+Пробел у человека переключает
		// раскладку или IME: добавляем Alt и остаёмся на пробеле.
		"Ctrl+Alt+Space",
		"Ctrl+Shift+Space",
		"Ctrl+Shift+D",
		"Ctrl+Alt+D",
		"Ctrl+Shift+F12",
		"Alt+Win+Space",
	}
}

// SortedSuggestions — подсказки по алфавиту (для окон, которым нужен порядок).
func SortedSuggestions() []string {
	found := append([]string(nil), Suggestions()...)
	sort.Strings(found)
	return found
}
