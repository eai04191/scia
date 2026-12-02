package main

import (
	"scia.tools/internal/humanreview"
	"scia.tools/internal/tool"
)

func main() { tool.Main(humanreview.Run) }
