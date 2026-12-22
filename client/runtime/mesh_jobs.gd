class_name MeshJobs
extends RefCounted
## Meshes made on WorkerThreadPool tasks and handed back to the main thread:
## the creator's bricks (CreatorStage) and the build canvases
## (SpaceCanvases). The owner starts jobs while there is room, takes what is
## done each frame, and waits for the rest before it goes.
##
## A key names what a job draws. Starting a key again makes the job already
## running for it old news: its result still comes, with `newest` false.
##
## An urgent job (an edit just made) is waited for in the frame after it
## started, so the edit shows within two frames; others come when they are
## done.

## What a job made: take() gives these.
class Made:
	extends RefCounted
	var key: Variant
	var result: Variant
	## No job for the same key was started after this one.
	var newest := false

	var _token := 0


## Jobs running at once, besides urgent ones.
var limit := 6

var _title := ""
var _jobs: Array = []  # [task id, frame to wait from or -1]
var _tokens := {}  # key -> its newest job's token
var _token := 0
var _mu := Mutex.new()
var _done: Array[Made] = []


## `title` names the tasks in a profiler.
func _init(at_once: int, title: String) -> void:
	limit = at_once
	_title = title


## True while a job that isn't urgent has to wait for the next frame.
func full() -> bool:
	return _jobs.size() >= limit


func is_empty() -> bool:
	return _jobs.is_empty()


## Runs `make` on a worker thread; what it returns is `key`'s result.
func start(key: Variant, make: Callable, urgent := false) -> void:
	_token += 1
	_tokens[key] = _token
	var m := Made.new()
	m.key = key
	m._token = _token
	_jobs.append([WorkerThreadPool.add_task(_run.bind(m, make), urgent, _title),
		Engine.get_process_frames() if urgent else -1])


## The jobs done since the last call, waiting for urgent ones started a
## frame ago.
func take() -> Array[Made]:
	var frame := Engine.get_process_frames()
	var left: Array = []
	for j: Array in _jobs:
		if WorkerThreadPool.is_task_completed(j[0]) or (j[1] >= 0 and j[1] < frame):
			WorkerThreadPool.wait_for_task_completion(j[0])
		else:
			left.append(j)
	_jobs = left
	_mu.lock()
	var out := _done
	_done = []
	_mu.unlock()
	for m in out:
		m.newest = _tokens.get(m.key, -1) == m._token
		if m.newest:
			_tokens.erase(m.key)
	return out


## Waits for every job; what they made is returned like take()'s.
func finish() -> Array[Made]:
	for j: Array in _jobs:
		WorkerThreadPool.wait_for_task_completion(j[0])
	_jobs.clear()
	return take()


## Worker thread.
func _run(m: Made, make: Callable) -> void:
	m.result = make.call()
	_mu.lock()
	_done.append(m)
	_mu.unlock()
