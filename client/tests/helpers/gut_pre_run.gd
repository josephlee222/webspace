extends GutHookScript
## Runs once before every GUT run (build.py passes -gpre_run_script): no test
## reaches a real server. The start page lists the spaces of the last server in
## the history, and test histories hold real addresses; a test that wants a
## server's list sets ServerSpaces.fake.


func run() -> void:
	ServerSpaces.fake = func(_url: String) -> PackedByteArray: return PackedByteArray()
	ServerSpaces.cache_dir = OS.get_cache_dir().path_join("webspace-gut-server-spaces-%d" % OS.get_process_id())
