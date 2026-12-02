package main

import (
	"scia.tools/internal/remoteworker"
	"scia.tools/internal/tool"
)

func main() { tool.Main(remoteworker.Run) }
