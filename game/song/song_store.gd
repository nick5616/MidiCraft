extends Node
## Autoload "Song": owns the song graph and makes sure work is never lost.
##
## - Autosave every 30 seconds when something changed, and on quit.
## - Versioned snapshots of the song graph you can roll back to.

signal loaded

const SAVE_PATH := "user://world.json"
const SNAP_DIR := "user://snapshots"
const AUTOSAVE_SECONDS := 30.0
const SNAPSHOT_SECONDS := 300.0
const MAX_SNAPSHOTS := 40

var graph: SongGraph
## Off for scripted captures and benchmarks, so they never touch your world.
var persist := true
var _saved_revision := -1
var _snap_revision := -1
var _autosave_t := 0.0
var _snapshot_t := 0.0


func _ready() -> void:
	get_tree().auto_accept_quit = false
	graph = SongGraph.new()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--capture"):
			persist = false
	if not persist or not _load_file(SAVE_PATH):
		graph = SongGraph.demo()
	_saved_revision = graph.revision
	_snap_revision = graph.revision
	loaded.emit()


func _process(delta: float) -> void:
	if not persist:
		return
	_autosave_t += delta
	_snapshot_t += delta
	if _autosave_t >= AUTOSAVE_SECONDS:
		_autosave_t = 0.0
		if graph.revision != _saved_revision:
			save_now()
	if _snapshot_t >= SNAPSHOT_SECONDS:
		_snapshot_t = 0.0
		if graph.revision != _snap_revision:
			snapshot("auto")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if persist:
			save_now()
		get_tree().quit()


func save_now() -> bool:
	var tmp := SAVE_PATH + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(graph.to_json())
	f.close()
	# Write-then-rename so a crash mid-save can't corrupt the world.
	var d := DirAccess.open("user://")
	if d.file_exists(SAVE_PATH.get_file()):
		d.remove(SAVE_PATH.get_file())
	d.rename(tmp.get_file(), SAVE_PATH.get_file())
	_saved_revision = graph.revision
	return true


func snapshot(label := "manual") -> String:
	DirAccess.make_dir_recursive_absolute(SNAP_DIR)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	var path := SNAP_DIR.path_join("%s %s.json" % [stamp, label])
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(graph.to_json())
	f.close()
	_snap_revision = graph.revision
	_prune_snapshots()
	return path


func list_snapshots() -> PackedStringArray:
	var d := DirAccess.open(SNAP_DIR)
	if d == null:
		return PackedStringArray()
	var files := d.get_files()
	files.sort()
	return files


## Rolls back to a snapshot. The current state is snapshotted first, so a
## rollback can itself be rolled back.
func restore_snapshot(file: String) -> bool:
	snapshot("before restore")
	return _load_file(SNAP_DIR.path_join(file))


func load_world(path: String) -> bool:
	snapshot("before load")
	return _load_file(path)


func new_world() -> void:
	snapshot("before new")
	var demo := SongGraph.demo()
	graph.load_dict(demo.to_dict())


func _load_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var text := FileAccess.get_file_as_string(path)
	return graph.load_json(text)


func _prune_snapshots() -> void:
	var files := list_snapshots()
	var extra := files.size() - MAX_SNAPSHOTS
	for i in maxi(0, extra):
		DirAccess.remove_absolute(SNAP_DIR.path_join(files[i]))
