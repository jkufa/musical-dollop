package origin

import "time"

// SetTimeout shortens a fetcher's patience for tests.
func (f *Fetcher) SetTimeout(timeout time.Duration) { f.timeout = timeout }

// IsComplete lets tests try many cut files without a connection for each.
var IsComplete = isComplete
