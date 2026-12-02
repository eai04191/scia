package main

import (
	"scia.tools/internal/guards"
	"scia.tools/internal/tool"
)

func main() { tool.Main(guards.Isolation) }
