package simdevices

import (
	"bytes"
	"encoding/json"
	"fmt"
	"strings"
)

type Device struct {
	Name, UDID, State, DeviceTypeIdentifier, DataPath string
	IsAvailable                                       *bool
	// Runtime はcom.apple.CoreSimulator.SimRuntime.iOS-27-2のようなランタイムの識別子。
	Runtime string `json:"-"`
}

// Description は、機種とOSのバージョンを返す。
func (d Device) Description() string {
	model := strings.TrimPrefix(d.DeviceTypeIdentifier, "com.apple.CoreSimulator.SimDeviceType.")
	system, version, _ := strings.Cut(strings.TrimPrefix(d.Runtime, "com.apple.CoreSimulator.SimRuntime."), "-")
	return strings.ReplaceAll(model, "-", " ") + "、" + system + " " + strings.ReplaceAll(version, "-", ".")
}

// 同名の端末が複数のランタイムにある場合も、simctlが返した順に選ぶ。
func Read(data []byte) ([]Device, error) {
	var document struct{ Devices json.RawMessage }
	if err := json.Unmarshal(data, &document); err != nil {
		return nil, err
	}
	decoder := json.NewDecoder(bytes.NewReader(document.Devices))
	token, err := decoder.Token()
	if err != nil {
		return nil, err
	}
	if token != json.Delim('{') {
		return nil, fmt.Errorf("simctl devices must be an object")
	}
	var result []Device
	for decoder.More() {
		runtime, err := decoder.Token()
		if err != nil {
			return nil, err
		}
		var group []Device
		if err := decoder.Decode(&group); err != nil {
			return nil, err
		}
		for i := range group {
			group[i].Runtime = runtime.(string)
		}
		result = append(result, group...)
	}
	_, err = decoder.Token()
	return result, err
}
