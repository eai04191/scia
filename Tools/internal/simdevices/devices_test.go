package simdevices

import (
	"testing"
)

func TestRuntimeOrderIsPreserved(t *testing.T) {
	data := []byte(`{"devices":{"runtime-2":[{"name":"Scia 1","udid":"first"}],"runtime-1":[{"name":"Scia 1","udid":"second","isAvailable":false}]}}`)
	got, err := Read(data)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || got[0].UDID != "first" || got[1].UDID != "second" || got[1].IsAvailable == nil || *got[1].IsAvailable {
		t.Fatalf("%+v", got)
	}
}
func TestMalformedGroupsFail(t *testing.T) {
	for _, text := range []string{`{}`, `{"devices":null}`, `{"devices":{"runtime":{}}}`, `{"devices":[]}`} {
		if _, err := Read([]byte(text)); err == nil {
			t.Fatalf("accepted %s", text)
		}
	}
}
