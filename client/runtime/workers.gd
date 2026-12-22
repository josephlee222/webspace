class_name Workers
extends RefCounted
## Waiting on the main thread for a WorkerThreadPool task.
##
## A plain WorkerThreadPool.wait_for_task_completion() can freeze the app for
## good. Work on another thread (a scene being built) may be waiting for the
## main thread to run its RenderingServer calls, and the task waited for may
## be queued behind it: phones give low-priority tasks one or two threads. So
## every wait goes through wait(), which keeps running those calls. ArchLint
## (plain_wait) fails on a plain one.

const POLL_USEC := 500


## Waits for `task` and collects it. Main thread only.
static func wait(task: int) -> void:
	while not WorkerThreadPool.is_task_completed(task):
		RenderingServer.force_sync()
		OS.delay_usec(POLL_USEC)
	WorkerThreadPool.wait_for_task_completion(task)
