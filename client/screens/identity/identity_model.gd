class_name IdentityModel
extends ScreenModel
## Backing up and restoring your identity (v0.3 M15.3, M15.4): the 24-word
## recovery phrase (shown once, then three of its words picked back) or a
## .wsid file sealed with a password; restore from typed words or a file.
## The sealing and opening (Argon2id, about half a second) run on a worker
## thread. The identity itself is the IdentityStore service.

## Internal: a worker task finished.
signal worker_finished

enum Step {
	BACKUP,  # choose phrase or file
	PHRASE,  # the 24 words
	CHECK,  # pick three of them back
	FILE,  # a password for the file
	RESTORE,  # choose phrase or file
	TYPE,  # type the 24 words
	OPEN,  # a password for the picked file
	WORKING,
	DONE,
}

const EXTENSION := "wsid"
const FILE_NAME := "webspace-identity.wsid"
const MIN_PASSWORD := 8
const MAX_FILE := 1 << 20
const CHECK_WORDS := 3
const CHECK_OPTIONS := 4
const SUGGESTIONS := 6
## Words a person types before the wrong one is pointed out.
const PHRASE_WORDS := 24

## Error texts by core error name.
const ERRORS := {
	"word_count": "That's %d words; the phrase has 24.",
	"unknown_word": "Word %d isn't one of the phrase words. Check its spelling.",
	"wrong_pick": "Word %d isn't right. Look at what you wrote down again.",
	"checksum": "Every word is known, but they don't fit together. Check for a typo or two swapped words.",
	"not_backup": "This isn't a Webspace identity file.",
	"version": "This file was made by a newer version of the app. Update the app to open it.",
	"cost": "This file asks for more memory than the app allows.",
	"wrong_password": "Wrong password, or the file is damaged.",
	"out_of_memory": "Not enough memory to open the file. Close other apps and try again.",
	"payload": "This file holds no identity the app can use.",
	"short": "Use at least 8 characters.",
	"mismatch": "The passwords don't match.",
	"save": "The file couldn't be saved.",
	"read": "The file couldn't be read.",
}

var step := Step.BACKUP
## The step a Back from this one returns to (-1: close).
var came_from := -1
## "" or an ERRORS key; error_arg fills its %d.
var error := ""
var error_arg := 0
var phrase := PackedStringArray()
## Where Back goes from each step (FILE: where it was opened from).
const PARENT := {Step.PHRASE: Step.BACKUP, Step.CHECK: Step.PHRASE, Step.TYPE: Step.RESTORE, Step.OPEN: Step.RESTORE}

## Restoring (else backing up).
var restoring := false
## Word positions (0-based) asked back, and the choices for each.
var asked: Array[int] = []
var options: Array[PackedStringArray] = []
var picks: Dictionary = {}  # position -> word
var typed := ""
var suggestions := PackedStringArray()
var file_name := ""
## The last finished action: "phrase", "file" or "restored".
var finished := ""

## Tests replace the store, the picker (func() -> FilePicker result) and
## the saver (func(bytes) -> {ok, cancelled}).
var store: IdentityStore
var picker: Callable
var saver: Callable

var _file := PackedByteArray()
var _task := -1


func _init() -> void:
	store = Services.find(Services.IDENTITY) as IdentityStore


## Starts at the backup or the restore choice.
func start(restore: bool) -> void:
	restoring = restore
	finished = ""
	_go(Step.RESTORE if restore else Step.BACKUP, -1)


## Seeds made before 0.3 that only a file carries.
func pinned_count() -> int:
	return store.pinned_count() if store else 0


func error_text() -> String:
	if error == "":
		return ""
	var t := TranslationServer.translate(ERRORS.get(error, error))
	return t % error_arg if "%d" in t else t


## Back: the step before, or false when the screen should close.
func back() -> bool:
	if came_from < 0 or step in [Step.WORKING, Step.DONE]:
		return false
	_go(came_from, PARENT.get(came_from, -1))
	return true


# --- backing up ------------------------------------------------------------


func show_phrase() -> void:
	phrase = store.phrase() if store else PackedStringArray()
	_go(Step.PHRASE, Step.BACKUP)


## "I wrote them down": three words to pick back, each among four.
func start_check() -> void:
	asked.clear()
	options.clear()
	picks.clear()
	var order := range(phrase.size())
	order.shuffle()
	for i in mini(CHECK_WORDS, order.size()):
		asked.append(order[i])
	asked.sort()
	for pos in asked:
		var choice := PackedStringArray([phrase[pos]])
		var others := Array(phrase).filter(func(w: String) -> bool: return w != phrase[pos])
		others.shuffle()
		for w: String in others:
			if choice.size() >= CHECK_OPTIONS:
				break
			if not w in choice:
				choice.append(w)
		var shuffled := Array(choice)
		shuffled.shuffle()
		options.append(PackedStringArray(shuffled))
	_go(Step.CHECK, Step.PHRASE)


func pick(pos: int, word: String) -> void:
	picks[pos] = word
	error = ""
	notify_changed()


func check_ready() -> bool:
	return picks.size() == asked.size()


## True when every picked word is right: the phrase counts as backed up.
func finish_check() -> bool:
	for pos: int in asked:
		if picks.get(pos, "") != phrase[pos]:
			error = "wrong_pick"
			error_arg = pos + 1
			picks.erase(pos)
			notify_changed()
			return false
	store.mark_backed_up(IdentityStore.BACKUP_PHRASE)
	_done("phrase")
	return true


func ask_password() -> void:
	_go(Step.FILE, step)


## Seals the identity with `password` and saves the file.
func save_file(password: String, again: String) -> void:
	if password.length() < MIN_PASSWORD:
		_fail("short")
		return
	if password != again:
		_fail("mismatch")
		return
	var payload := store.export_payload()
	var random := Crypto.new().generate_random_bytes(40)
	_go(Step.WORKING, -1)
	var sealed: PackedByteArray = await _on_worker(func() -> Variant:
		return ClassDB.class_call_static("WebspaceIdentity", "seal_backup", payload, password, random))
	if sealed.is_empty():
		_go(Step.FILE, Step.BACKUP)
		_fail("save")
		return
	var saved: Dictionary
	if saver.is_valid():
		saved = await saver.call(sealed)
	else:
		saved = await FilePicker.new().save(TranslationServer.translate("Save your identity"), FILE_NAME,
			PackedStringArray([EXTENSION]), sealed)
	if not saved.get("ok", false):
		_go(Step.FILE, Step.BACKUP)
		if not saved.get("cancelled", false):
			_fail("save")
		return
	store.mark_backed_up(IdentityStore.BACKUP_FILE)
	_done("file")


# --- restoring -------------------------------------------------------------


func type_phrase() -> void:
	typed = ""
	suggestions = PackedStringArray()
	_go(Step.TYPE, Step.RESTORE)


## The typed words so far: suggestions complete the last one.
func set_typed(text: String) -> void:
	typed = text
	error = ""
	var words := words_of(text)
	var last := "" if text.ends_with(" ") or words.is_empty() else words[-1]
	suggestions = PackedStringArray()
	if last.length() >= 1 and ClassDB.class_exists("WebspaceIdentity"):
		suggestions = ClassDB.class_call_static("WebspaceIdentity", "suggest_words", last, SUGGESTIONS)
		if suggestions.size() == 1 and suggestions[0] == last.to_lower():
			suggestions = PackedStringArray()
	notify_changed()


## The text with its last word replaced by `word`, and a space.
func complete(word: String) -> String:
	var words := words_of(typed)
	if not typed.ends_with(" ") and not words.is_empty():
		words.remove_at(words.size() - 1)
	words.append(word)
	return " ".join(words) + " "


func word_count() -> int:
	return words_of(typed).size()


static func words_of(text: String) -> PackedStringArray:
	return text.strip_edges().to_lower().replace("\n", " ").replace("\t", " ").split(" ", false)


## Becomes the person of the typed phrase.
func restore_phrase() -> bool:
	var r: Dictionary = ClassDB.class_call_static("WebspaceIdentity", "read_phrase", words_of(typed))
	if not r.ok:
		_fail(r.error)
		error_arg = word_count() if r.error == "word_count" else int(r.word) + 1
		notify_changed()
		return false
	store.restore_root(r.root)
	_done("restored")
	return true


## Picks a .wsid file, then asks its password.
func pick_file() -> bool:
	var picked: Dictionary
	if picker.is_valid():
		picked = await picker.call()
	else:
		picked = await FilePicker.new().pick(TranslationServer.translate("Choose your identity file"),
			PackedStringArray([EXTENSION]), MAX_FILE)
	if picked.get("cancelled", false):
		return false
	if not picked.get("ok", false):
		_fail("not_backup" if picked.get("too_large", false) else "read")
		return false
	_file = picked.bytes
	file_name = String(picked.get("name", ""))
	_go(Step.OPEN, Step.RESTORE)
	return true


## Opens the picked file with `password` and becomes its person.
func open_file(password: String) -> void:
	var file := _file
	_go(Step.WORKING, -1)
	var r: Dictionary = await _on_worker(func() -> Variant:
		return ClassDB.class_call_static("WebspaceIdentity", "open_backup", file, password))
	if not r.ok:
		_go(Step.OPEN, Step.RESTORE)
		_fail(r.error)
		return
	if not store.import_payload(r.payload):
		_go(Step.OPEN, Step.RESTORE)
		_fail("payload")
		return
	_file = PackedByteArray()
	_done("restored")


# --- plumbing --------------------------------------------------------------


func _go(s: int, from: int) -> void:
	step = s
	came_from = from
	error = ""
	notify_changed()


func _fail(kind: String) -> void:
	error = kind
	error_arg = 0
	notify_changed()


func _done(what: String) -> void:
	finished = what
	phrase = PackedStringArray()  # not kept in memory longer than needed
	typed = ""
	_go(Step.DONE, -1)


## Runs `fn` on a worker thread and returns its result on the main thread.
func _on_worker(fn: Callable) -> Variant:
	var box := {}
	var job := func() -> void:
		box.value = fn.call()
		_worker_done.call_deferred()
	_task = WorkerThreadPool.add_task(job, false, "identity backup")
	await worker_finished
	return box.get("value")



func _worker_done() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	worker_finished.emit()
