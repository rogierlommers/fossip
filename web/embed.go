package web

import "embed"

// Files contains the production web client shipped with Fossip.
//
//go:embed dist
var Files embed.FS
