//go:build !windows

// Те же команды, что в hidden.go, для систем, где окно консоли не заводится
// само (Android, Linux). Правило «чужую программу только через hidden» там не
// действует: чужой программы с окном нет.
package hidden

import (
	"context"
	"os/exec"
)

// Command — команда без особых условий запуска.
func Command(name string, args ...string) *exec.Cmd { return exec.Command(name, args...) }

// CommandContext — то же, но с отменой.
func CommandContext(ctx context.Context, name string, args ...string) *exec.Cmd {
	return exec.CommandContext(ctx, name, args...)
}
