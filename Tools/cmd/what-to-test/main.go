package main

import (
	"scia.tools/internal/tool"
	"scia.tools/internal/whattotest"
)

func main() { tool.Main(whattotest.Run) }
