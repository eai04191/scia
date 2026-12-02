package main

import (
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
)

func main() { tool.Main(steptime.Run) }
