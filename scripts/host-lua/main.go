// Command host-lua runs a Lua file in gopher-lua, the engine mahresources runs plugins in. It differs
// from plain Lua in ways that no other interpreter shows, see "Tests" in docs/architecture.md.
package main

import (
	"fmt"
	"os"

	lua "github.com/yuin/gopher-lua"
)

func main() {
	L := lua.NewState()
	defer L.Close()
	arg := L.NewTable()
	for i, a := range os.Args[1:] {
		arg.RawSetInt(i, lua.LString(a))
	}
	L.SetGlobal("arg", arg)
	if err := L.DoFile(os.Args[1]); err != nil {
		fmt.Fprintln(os.Stderr, "lua:", err)
		os.Exit(1)
	}
}
