package syndication

import (
	"errors"
	"fmt"
	"log/slog"
	"runtime"
	"runtime/debug"
)

// errCrashed is what a panic while handling publisher data becomes. It is
// stored and shown as a feed's last error, so it carries no details.
var errCrashed = errors.New("unexpected failure while reading this content; the server log has the details")

// contained runs work on publisher data and turns a panic into errCrashed.
// Refreshes and chapter lookups run on background goroutines, where a panic
// would end the whole process, and again at the next refresh of the same feed.
//
// It protects only the goroutine that calls it: work must not start others.
func contained(logger *slog.Logger, operation string, id int64, work func() error) (err error) {
	defer func() {
		recovered := recover()
		if recovered == nil {
			return
		}
		// Runtime errors such as an index out of range are safe to log. Any
		// other value may quote the content or a private feed URL.
		reason := fmt.Sprintf("panic of type %T", recovered)
		if runtimeErr, ok := recovered.(runtime.Error); ok {
			reason = runtimeErr.Error()
		}
		logger.Error("recovered from a crash on publisher content", "operation", operation, "id", id, "panic", reason, "stack", string(debug.Stack()))
		err = errCrashed
	}()
	return work()
}
