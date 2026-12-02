package main

import (
	"scia.tools/internal/checklogged"
	"scia.tools/internal/tool"
)

func main() { tool.Main(checklogged.Run) }
