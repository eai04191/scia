package main

import (
	"scia.tools/internal/knownservers"
	"scia.tools/internal/tool"
)

func main() { tool.Main(knownservers.Run) }
