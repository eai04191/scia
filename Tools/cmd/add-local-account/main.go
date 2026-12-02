package main

import (
	"scia.tools/internal/localaccount"
	"scia.tools/internal/tool"
)

func main() { tool.Main(localaccount.Run) }
