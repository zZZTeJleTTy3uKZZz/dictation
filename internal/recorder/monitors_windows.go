//go:build windows

package recorder

import (
	"syscall"
	"unsafe"
)

// Monitor — экран машины.
type Monitor struct {
	Left, Top, Width, Height int32
}

// Monitors — экраны машины, первым основной.
//
// Нужны, чтобы писать один экран, а не всё разом: на двух мониторах «весь
// рабочий стол» — это полоса, где половина кадра занята посторонним.
func Monitors() []Monitor {
	user32 := syscall.NewLazyDLL("user32.dll")
	enum := user32.NewProc("EnumDisplayMonitors")
	aware := user32.NewProc("SetProcessDPIAware")
	// Без этого Windows отдаёт размеры в «логических» точках, и вырезанная
	// область не совпадает с настоящим экраном на мониторе с масштабом.
	_, _, _ = aware.Call()

	found := make([]Monitor, 0, 2)
	callback := syscall.NewCallback(func(_, _ uintptr, rect *struct{ Left, Top, Right, Bottom int32 }, _ uintptr) uintptr {
		found = append(found, Monitor{
			Left: rect.Left, Top: rect.Top,
			Width: rect.Right - rect.Left, Height: rect.Bottom - rect.Top,
		})
		return 1
	})
	_, _, _ = enum.Call(0, 0, callback, 0)
	_ = unsafe.Pointer(nil)
	return found
}
