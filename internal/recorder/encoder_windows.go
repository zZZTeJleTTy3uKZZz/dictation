//go:build windows

package recorder

import "github.com/zZZTeJleTTy3uKZZz/dictation/internal/audioenc"

// startEncoder — поднять помощника сжатия: файл, куда писать, и какой кодек.
//
// Вынесено отдельным файлом под Windows нарочно: audioenc собирается только
// здесь, а recorder — тоже Windows-пакет, но его подписи (качество записи,
// битрейт, сколько весит час) нужны переносимому ядру настроек и на других
// системах.
// encoder — кодировщик дорожки. Имя своё: роду поля в recorder без Windows
// нужен только признак «есть он или нет», и держать его отдельно от типа
// звуковой библиотеки незачем.
type encoder = audioenc.Encoder

func startEncoder(dir, base string, rate int) (*audioenc.Encoder, error) {
	return audioenc.StartWithCodec(audioenc.Helper(), dir, base, rate, TrackBitrate, audioenc.CodecMP3)
}
