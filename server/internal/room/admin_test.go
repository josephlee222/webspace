package room

import "testing"

// A round trip too fast for the clock (Windows) is still a measured one: the
// admin page shows 0 as "not measured yet".
func TestSetPingKeepsAFastRoundTrip(t *testing.T) {
	c := &Client{}
	if c.pingNanos.Load() != 0 {
		t.Fatal("measured before the first ping")
	}
	c.SetPing(0)
	if c.pingNanos.Load() == 0 {
		t.Fatal("a round trip of 0 reads as not measured")
	}
}
