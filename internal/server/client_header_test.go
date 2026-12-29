package server

import (
	"net/http/httptest"
	"testing"
)

func TestNativeWritesNeedTheClientHeader(t *testing.T) {
	request := httptest.NewRequest("POST", "/api/feeds", nil)
	request.Header.Set("X-Fossip-Client", "ios")
	if !safeWriteRequest(request) || networkEventClient(request) != "ios" {
		t.Error("write not recognized as the iOS app")
	}
	if safeWriteRequest(httptest.NewRequest("POST", "/api/feeds", nil)) {
		t.Error("a write without client header or origin was accepted")
	}
}
