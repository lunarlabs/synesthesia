@tool

class_name SynRoadSongPak
extends Resource

const TEMP_SONG_DATA_PATH = "user://temp_song_data.zip"

static var _err: Error = OK

@export var pak_name: String = "New SongPak"
@export var pak_banner_image: String = ""
@export var pak_default_cover: String = ""
@export var pak_songs: Array[SongData] = []
@export var pak_courses: Array[SynRoadCourse] = []


func export_pak(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	if pak_name.strip_edges().is_empty():
		push_error("Cannot export a pak with no name.")
		return ERR_CANT_CREATE
	if pak_songs.is_empty():
		push_error("Cannot export an empty pak.")
		return ERR_CANT_CREATE

	var writer := ZIPPacker.new()
	var err := writer.open(path)
	if err != OK:
		return err

	var manifest: Dictionary = {
		"name": pak_name.strip_edges(),
		"songs": [],
		"courses": [],
	}

	var banner_path := _resolved_file_path(pak_banner_image)
	if not banner_path.is_empty() and FileAccess.file_exists(banner_path):
		manifest["banner"] = "banner.png"
		err = _pack_file(writer, "banner.png", banner_path)
		if err != OK:
			writer.close()
			return err

	var default_cover_path := _resolved_file_path(pak_default_cover)
	if not default_cover_path.is_empty() and FileAccess.file_exists(default_cover_path):
		manifest["default_cover"] = "cover.png"
		err = _pack_file(writer, "cover.png", default_cover_path)
		if err != OK:
			writer.close()
			return err

	var used_song_names: Dictionary = {}
	for song: SongData in pak_songs:
		if song == null:
			push_error("Cannot export pak: song list contains an empty entry.")
			writer.close()
			return ERR_INVALID_DATA

		var song_name := song.resource_path.get_file().get_basename()
		if song_name.is_empty():
			song_name = song.title.validate_filename()
		if song_name.is_empty():
			song_name = "song"
		var base_name := song_name
		var suffix := 1
		while used_song_names.has(song_name):
			song_name = "%s_%d" % [base_name, suffix]
			suffix += 1
		used_song_names[song_name] = true

		err = song.make_zip(TEMP_SONG_DATA_PATH)
		if err != OK:
			push_error("Could not create song archive for %s: %s" % [song_name, err])
			writer.close()
			return err

		var song_zip_entry := "songs".path_join(song_name + ".zip")
		err = _pack_file(writer, song_zip_entry, TEMP_SONG_DATA_PATH)
		if err != OK:
			push_error("Could not add song archive for %s: %s" % [song_name, err])
			writer.close()
			return err
		manifest["songs"].append(song_name)

	# Course serialization is not implemented yet; retain the manifest key for
	# forward compatibility with the pak format.
	manifest["courses"] = []

	err = _pack_buffer(writer, "manifest.json", JSON.stringify(manifest).to_utf8_buffer())
	if err != OK:
		writer.close()
		return err

	return writer.close()


static func import_pak(path: String) -> SynRoadSongPak:
	const PAK_DIRECTORY := "user://song_paks/"
	const MANIFEST_FILENAME := "manifest.json"

	_err = OK
	if path.is_empty() or not FileAccess.file_exists(path):
		_err = ERR_FILE_NOT_FOUND
		return null

	var reader := ZIPReader.new()
	_err = reader.open(path)
	if _err != OK:
		return null

	if not reader.file_exists(MANIFEST_FILENAME):
		push_error("Song pak has no manifest.json file.")
		reader.close()
		_err = ERR_FILE_NOT_FOUND
		return null

	var manifest_text := reader.read_file(MANIFEST_FILENAME).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(manifest_text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid song pak manifest.")
		reader.close()
		_err = ERR_PARSE_ERROR
		return null

	var data: Dictionary = parsed
	var imported_name := str(data.get("name", "")).strip_edges()
	if imported_name.is_empty():
		push_error("Song pak manifest has no name.")
		reader.close()
		_err = ERR_INVALID_DATA
		return null

	var song_entries: Variant = data.get("songs", null)
	if not (song_entries is Array) or song_entries.is_empty():
		push_error("Song pak manifest has no valid songs list.")
		reader.close()
		_err = ERR_INVALID_DATA
		return null

	var folder_name := imported_name.validate_filename()
	if folder_name.is_empty():
		folder_name = "ImportedSongPak"
	var folder_path := PAK_DIRECTORY.path_join(folder_name)
	if DirAccess.dir_exists_absolute(folder_path):
		push_error("Song pak folder already exists: %s" % folder_path)
		reader.close()
		_err = ERR_ALREADY_EXISTS
		return null

	_err = DirAccess.make_dir_recursive_absolute(folder_path)
	if _err != OK:
		reader.close()
		return null

	var result := SynRoadSongPak.new()
	result.pak_name = imported_name

	if data.has("banner"):
		var banner_entry := str(data.get("banner", "")).strip_edges()
		if banner_entry.is_empty() or not reader.file_exists(banner_entry):
			push_warning("Banner entry is missing or invalid; skipping it.")
		else:
			_err = _extract_file(reader, banner_entry, folder_path)
			if _err != OK:
				push_error("Failed to extract pak banner: %s" % banner_entry)
				reader.close()
				return null
			result.pak_banner_image = folder_path.path_join(banner_entry.get_file())

	if data.has("default_cover"):
		var cover_entry := str(data.get("default_cover", "")).strip_edges()
		if cover_entry.is_empty() or not reader.file_exists(cover_entry):
			push_warning("Default-cover entry is missing or invalid; skipping it.")
		else:
			_err = _extract_file(reader, cover_entry, folder_path)
			if _err != OK:
				push_error("Failed to extract pak default cover: %s" % cover_entry)
				reader.close()
				return null
			result.pak_default_cover = folder_path.path_join(cover_entry.get_file())

	# SongData.import_zip() accepts a filesystem path, so materialize each
	# nested archive in a temporary directory before importing it.
	var temp_dir := DirAccess.create_temp("songpak")
	if temp_dir == null:
		reader.close()
		_err = DirAccess.get_open_error()
		return null
	var temp_paths: Array[String] = []
	var seen_song_names: Dictionary = {}
	for song_entry in song_entries:
		if typeof(song_entry) != TYPE_STRING:
			push_error("Song pak manifest contains a non-string song entry.")
			reader.close()
			_err = ERR_INVALID_DATA
			return null

		var song_name := str(song_entry).get_file()
		if song_name.ends_with(".zip"):
			song_name = song_name.get_basename()
		song_name = song_name.validate_filename()
		if song_name.is_empty() or seen_song_names.has(song_name):
			push_error("Song pak manifest contains an empty or duplicate song entry.")
			reader.close()
			_err = ERR_INVALID_DATA
			return null
		seen_song_names[song_name] = true

		var archive_entry := "songs".path_join(song_name + ".zip")
		if not reader.file_exists(archive_entry):
			push_error("Song archive is missing from pak: %s" % archive_entry)
			reader.close()
			_err = ERR_FILE_NOT_FOUND
			return null

		var temp_path := temp_dir.get_current_dir().path_join(song_name + ".zip")
		var temp_file := FileAccess.open(temp_path, FileAccess.WRITE)
		if temp_file == null:
			reader.close()
			_err = FileAccess.get_open_error()
			return null
		temp_file.store_buffer(reader.read_file(archive_entry))
		_err = temp_file.get_error()
		temp_file.close()
		if _err != OK:
			reader.close()
			return null
		temp_paths.append(temp_path)

	_err = reader.close()
	if _err != OK:
		return null

	# Songs that belong to a pack live inside the pack's folder
	# (user://song_paks/<pack>/<song>/), not in the shared user://song/ folder.
	for temp_path in temp_paths:
		var song := SongData.import_zip(temp_path, folder_path)
		if song == null:
			_err = SongData.get_import_error()
			push_error("Could not import song archive %s: %s" % [temp_path.get_file(), _err])
			return null
		result.pak_songs.append(song)

	var pak_resource_path := PAK_DIRECTORY.path_join(folder_name + ".tres")
	_err = ResourceSaver.save(result, pak_resource_path)
	if _err != OK:
		push_error("Could not save imported song pak resource: %s" % _err)
		return null

	_err = OK
	return result


static func _resolved_file_path(path: String) -> String:
	if path.is_empty():
		return ""
	return ResourceUID.ensure_path(path)


static func _pack_file(writer: ZIPPacker, zip_entry_name: String, source_path: String) -> Error:
	var file := FileAccess.open(_resolved_file_path(source_path), FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()
	var bytes := file.get_buffer(file.get_length())
	var read_err := file.get_error()
	file.close()
	if read_err != OK and read_err != ERR_FILE_EOF:
		return read_err
	return _pack_buffer(writer, zip_entry_name, bytes)


static func _pack_buffer(writer: ZIPPacker, zip_entry_name: String, bytes: PackedByteArray) -> Error:
	if zip_entry_name.is_empty():
		return ERR_INVALID_PARAMETER
	var err := writer.start_file(zip_entry_name)
	if err != OK:
		return err
	err = writer.write_file(bytes)
	var close_file_err := writer.close_file()
	if err != OK:
		return err
	return close_file_err


static func _extract_file(reader: ZIPReader, archive_filename: String, destination: String) -> Error:
	if archive_filename.is_empty() or not reader.file_exists(archive_filename):
		return ERR_FILE_NOT_FOUND
	var safe_filename := archive_filename.get_file()
	if safe_filename.is_empty() or safe_filename == "." or safe_filename == "..":
		return ERR_INVALID_DATA
	var out_path := destination.path_join(safe_filename)
	var file := FileAccess.open(out_path, FileAccess.WRITE)
	if file == null:
		push_error("Failed to create file: %s" % out_path)
		return FileAccess.get_open_error()
	file.store_buffer(reader.read_file(archive_filename))
	var write_err := file.get_error()
	file.close()
	return write_err


static func get_import_error() -> Error:
	return _err
