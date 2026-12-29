package server

import (
	"net/http/httptest"
	"testing"
)

func TestNativeWritesAcceptTheCurrentAndFormerClientHeader(t *testing.T) {
	for _, header := range []string{"X-Fossip-Client", "X-CastDock-Client"} {
		request := httptest.NewRequest("POST", "/api/feeds", nil)
		request.Header.Set(header, "ios")
		if !safeWriteRequest(request) || networkEventClient(request) != "ios" {
			t.Errorf("%s: write not recognized as the iOS app", header)
		}
	}
	if safeWriteRequest(httptest.NewRequest("POST", "/api/feeds", nil)) {
		t.Error("a write without client header or origin was accepted")
	}
}
