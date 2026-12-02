package main

import (
	"scia.tools/internal/refguard"
	"scia.tools/internal/tool"
)

func main() { tool.Main(refguard.Run) }
