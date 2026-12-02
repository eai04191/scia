package main

import (
	"scia.tools/internal/buildutil"
	"scia.tools/internal/tool"
)

func main() { tool.Main(buildutil.StripDebugScheme) }
