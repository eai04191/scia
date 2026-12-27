package main

import (
	"scia.tools/internal/agentshim"
	"scia.tools/internal/tool"
)

func main() { tool.Main(agentshim.Run) }
