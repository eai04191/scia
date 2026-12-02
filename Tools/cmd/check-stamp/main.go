package main

import (
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/tool"
)

func main() { tool.Main(checkstamp.Run) }
