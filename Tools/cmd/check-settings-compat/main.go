package main

import (
	"scia.tools/internal/settingscompat"
	"scia.tools/internal/tool"
)

func main() { tool.Main(settingscompat.Run) }
