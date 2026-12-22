@tool
extends Resource
class_name SongData
## Represents the data for a song in the game.
##
## This class stores all the metadata and configuration needed to play a song,
## including MIDI file reference, song information, track data, timing settings,
## and audio resources.

## Folder that holds songs which are not part of a pack.
const DEFAULT_SONG_DIRECTORY := "user://song/"

const MICROSECONDS_PER_MINUTE = 60_000_000.0
const MIDI_META_TEMPO_EVENT = 0x51

const DIFFICULTY_LEVELS = [96, 102, 108, 114] # MIDI note offsets for Easy, Medium, Hard, Expert

const INSTRUMENT_NAMES = [
	"drums",
	"bass",
	"guitar",
	"synth",
	"vocals",
	"fx",
]

var _midi_data: MidiResource
var _cached_midi_track_names: Array[String] = []
static var _s_err: Error = OK

##Path to the MIDI file for this song
@export_file("*.mid") var midi_file:
	set(value):
		if  midi_file != value:
			midi_file = value
			_midi_data = null
			emit_changed()

@export_category("Song Info")

##Short title of the song
@export var title: String = "Unknown Track":
	set(value):
		if  title != value:
			title = value.strip_edges()
			emit_changed()

## Subtitle of the song
@export var sub_title: String = "":
	set(value):
		if  sub_title != value:
			sub_title = value.strip_edges()
			emit_changed()

## Name of the artist or composer
@export var artist: String = "Unknown Artist":
	set(value):
		if  artist != value:
			artist = value.strip_edges()
			emit_changed()

##  Musical genre classification
@export var genre: String = "Unknown Genre":
	set(value):
		if  genre != value:
			genre = value.strip_edges()
			emit_changed()

## The game the song is from
@export var source: String = "":
	set(value):
		if  source != value:
			source = value.strip_edges()
			emit_changed()

@export_file("*.png", "*.jpg", "*.jpeg") var cover_art: String = "":
	set(value):
		if  cover_art != value:
			cover_art = value
			emit_changed()

## Description or background information about the song
@export_multiline var description: String:
	set(value):
		if  description != value:
			description = value
			emit_changed()

@export var license: String:
	set(value):
		if  license != value:
			license = value
			emit_changed()

@export_multiline var attribution: String:
	set(value):
		if  attribution != value:
			attribution = value
			emit_changed()

@export_category("Tracks and Audio")

## Array of SongTrackData resources representing each track in the song
@export var tracks: Array[SongTrackData]

## Path to the audio file for the song's main track
@export_file("*.wav", "*.mp3", "*.ogg") var click_track = "":
	set(value):
		if  click_track != value:
			click_track = value
			emit_changed()

@export_file("*.wav", "*.mp3", "*.ogg") var preview_audio = "":
	set(value):
		if  preview_audio != value:
			preview_audio = value
			emit_changed()

@export_file("*.wav", "*.mp3", "*.ogg") var selection_audio = "":
	set(value):
		if  selection_audio != value:
			selection_audio = value
			emit_changed()

@export_category("Gameplay")

@export_range(0.5, 2.0, 0.1) var scale_fudge_factor: float = 1.0:
	set(value):
		if  scale_fudge_factor != value:
			scale_fudge_factor = value
			emit_changed()

## Number of measures to lead in before gameplay starts
@export_range(0, 500, 1) var lead_in_measures: int = 4:
	set(value):
		if  lead_in_measures != value:
			lead_in_measures = value
			emit_changed()

## Number of playable measures in the song
@export_range(0, 500, 1) var playable_measures: int = 100:
	set(value):
		if  playable_measures != value:
			playable_measures = value
			emit_changed()

## Array of measure indices where checkpoints occur
@export var checkpoints: Array[int]

## Whether to use a fixed BPM value instead of reading from the MIDI file
@export var bpm_fix: bool = false:
	set(value):
		if  bpm_fix != value:
			bpm_fix = value
			emit_changed()

## Fixed BPM value to use if bpm_fix is true
@export var fixed_bpm: float = 120.0:
	set(value):
		if  fixed_bpm != value:
			fixed_bpm = value
			emit_changed()

var _bpm = NAN
var _err = Error.ERR_INVALID_DATA
var _midi_mutex: Mutex = Mutex.new()

var long_title: String:
	get:
		return "%s %s" % [title, sub_title] if not sub_title.is_empty() else title

var midi_error: Error:
	get:
		if not _midi_data:
			_load_midi_data()
		return _err

var ticks_per_beat: int:
	get:
		if !_midi_data:
			_load_midi_data()
		return _midi_data.division

var midi_data: MidiResource:
	get:
		if !_midi_data:
			_load_midi_data()
		return _midi_data

## An array containing the names of all tracks in the song.
## Each element represents a unique track identifier or name.
var track_names: Array[String]:
	get:
		if !_midi_data:
			_load_midi_data()
		if _cached_midi_track_names.size() == 0:
			var names: Array[String] = []
			for i in _midi_data.tracks.size():
				for event in _midi_data.tracks[i].events:
					if event["type"] == "meta" and event["subtype"] == 3:
						names.append(event["data"])
						break
			_cached_midi_track_names = names
		if _cached_midi_track_names.size() == 0:
			push_warning("No track names found in MIDI data.")
			printerr("No track names found in MIDI data!")
		return _cached_midi_track_names

## A dictionary mapping song track names to their storage locations.
## 
## Keys are track names (String) and values are integer location identifiers.
## Used to store and retrieve the physical or logical location of each track in the song.
var song_track_locations: Dictionary[String, int]:
	get:
		call_deferred("_get_song_track_locations")
		return _get_song_track_locations()

## The beats per minute (BPM) of the song.
## This value determines the tempo/speed of the music.
var bpm: float:
	get:
		if bpm_fix:
			return fixed_bpm
		elif !_midi_data:
			_load_midi_data()
		if is_nan(_bpm):
			for event in _midi_data.tracks[0].events:
				if event["type"] == "meta" and event["subtype"] == MIDI_META_TEMPO_EVENT:
					_bpm = MICROSECONDS_PER_MINUTE / float(event["data"])
			if is_nan(_bpm):
				push_warning("No tempo event found in MIDI data.")
				return 120.0 # Default BPM if not found
		return _bpm

## The duration of one beat in seconds.
## Calculated as 60.0 / BPM (beats per minute).
## Used for timing-related calculations in rhythm-based gameplay.
var seconds_per_beat: float:
	get:
		if bpm_fix:
			return 60.0 / fixed_bpm
		else:
			return 60 / bpm

var total_measures: int:
	get:
		return lead_in_measures + playable_measures

func get_file_paths() -> Dictionary:
	var result: Dictionary = {}
	if resource_path.is_empty():
		push_error("Tried to get file path of unsaved resource.")
		return {}
	var song_name = resource_path.get_file()
	result["song"] = (ProjectSettings.globalize_path(resource_path))
	if not FileAccess.file_exists(midi_file):
		push_error(song_name + ": Required midi file missing")
		return {}
	result["midi"] = ProjectSettings.globalize_path(midi_file)
	if not FileAccess.file_exists(click_track):
		push_error(song_name + ": Required audio file missing")
		return {}
	result["click_track"] = ProjectSettings.globalize_path(click_track)
	var optional_files = {
		"preview_audio": preview_audio,
		"selection_audio": selection_audio,
		"cover_art": cover_art,
	}
	for key: String in optional_files:
		var path = optional_files[key]
		if not path.is_empty() and FileAccess.file_exists(path):
			result[key] = ProjectSettings.globalize_path(path)
	result["tracks"] = []
	for track: SongTrackData in tracks:
		if not FileAccess.file_exists(track.audio_file):
			push_error(song_name + ": Required track audio file missing")
			return {}
		result["tracks"].append(ProjectSettings.globalize_path(track.audio_file))
	return result

## Returns a dictionary mapping timestamps to note values for a specific track and difficulty.
##
## This function retrieves the note mapping for a given track at a specified difficulty level.
## The difficulty offset adjusts which difficulty tier of notes to retrieve.
##
## @param track: The track index to get notes from
## @param difficulty_offset: The offset value to determine the difficulty level
## @return: A Dictionary where keys are timestamps (float) and values are note identifiers (int)
func get_note_map_from_track(track: int, difficulty_offset: int) -> Dictionary[float, int]:
	var time_start = Time.get_ticks_usec()
	var note_map: Dictionary[float, int] = {}
	var tick := 0
	for i in _midi_data.tracks[track].events.size():
		var event = _midi_data.tracks[track].events[i]
		tick += event.delta
		if event.subtype == MIDI_MESSAGE_NOTE_ON and event.data > 0:
			var note_offset: int = event.note - difficulty_offset
			if note_offset == 0 or note_offset == 2 or note_offset == 4:
				var beat_position: float = float(tick) / float(ticks_per_beat)
				@warning_ignore("integer_division")
				var lane_idx = note_offset / 2
				note_map[beat_position] = lane_idx
	note_map.sort()
	if note_map.size() == 0:
		print("No valid notes found in track %d with difficulty offset %d." % [track, difficulty_offset])
	@warning_ignore("integer_division")
	print("Loaded note map %d in %d ms" % [track, (Time.get_ticks_usec() - time_start) / 1000])
	return note_map

func has_difficulty(difficulty_offset: int) -> bool:
	for track in tracks:
		var mdt = _midi_data.tracks[song_track_locations[track.midi_track_name]]
		for event in mdt.events:
			if event.subtype == MIDI_MESSAGE_NOTE_ON and event.data > 0:
				var note_offset: int = event.note - difficulty_offset
				if note_offset == 0 or note_offset == 2 or note_offset == 4:
					return true
	return false

func get_difficulties() -> Array[int]:
	var result: Array[int] = []
	for i in DIFFICULTY_LEVELS:
		if has_difficulty(i):
			result.append(i)
	return result

func _load_midi_data() -> void:
	_midi_mutex.lock()
	if _midi_data:
		_midi_mutex.unlock()
		return
	var time_start = Time.get_ticks_usec()
	var new_midi_data = MidiResource.new()
	var new_err = new_midi_data.load_file(ResourceUID.ensure_path(midi_file))
	assert(new_err == OK)
	if new_err != OK:
		push_error("Failed to load MIDI data from %s" % midi_file)
	_err = new_err
	_midi_data = new_midi_data
	@warning_ignore("integer_division")
	print("Loaded MIDI data in %d ms" % ((Time.get_ticks_usec() - time_start) / 1000))
	_midi_mutex.unlock()

func _get_song_track_locations() -> Dictionary[String, int]:
	if !_midi_data:
		_load_midi_data()
	var locations: Dictionary[String, int] = {}
	var cached_names = track_names
	for i in tracks.size():
		var index = cached_names.find(tracks[i].midi_track_name)
		assert(index != -1, "Track name %s not found in MIDI data." % tracks[i].midi_track_name)
		if index != -1:
			locations[tracks[i].midi_track_name] = index
		else:
			push_error("Track name %s not found in MIDI data." % tracks[i].midi_track_name)
	return locations

func get_audio_stream_synchronized() -> AudioStreamSynchronized:
	var result: AudioStreamSynchronized = AudioStreamSynchronized.new()
	result.stream_count = tracks.size() + 1
	result.set_sync_stream(0, _load_audio_stream(click_track))
	result.set_sync_stream_volume(0, -10.)
	for i in tracks.size():
		result.set_sync_stream(i + 1, _load_audio_stream(tracks[i].audio_file))
		result.set_sync_stream_volume(i + 1, -6.0)
	return result

func _load_audio_stream(path: String) -> AudioStream:
	path = ResourceUID.ensure_path(path)
	var result
	if not FileAccess.file_exists(path):
		push_error("Audio file not found: %s" % path)
		return null
	match path.get_extension():
		"mp3":
			result = AudioStreamMP3.load_from_file(path)
			return result
		"ogg":
			result = AudioStreamOggVorbis.load_from_file(path)
			return result
		_:
			push_error("Unrecognized audio file format: %s" % path)
			return null

func get_cover_art_image() -> Image:
	if cover_art.is_empty():
		return null
	var path = ResourceUID.ensure_path(cover_art)
	if not FileAccess.file_exists(path):
		push_error("Cover art file not found: %s" % path)
		return null
	var image = Image.new()
	var err = image.load(path)
	if err != OK:
		push_error("Failed to load cover art image: %s" % path)
		return null
	return image

func make_zip(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER

	var midi_source := _resolved_file_path(midi_file)
	var click_source := _resolved_file_path(click_track)
	if midi_source.is_empty() or not FileAccess.file_exists(midi_source):
		push_error("Required MIDI file is missing: %s" % midi_file)
		return ERR_FILE_NOT_FOUND
	if click_source.is_empty() or not FileAccess.file_exists(click_source):
		push_error("Required click-track audio file is missing: %s" % click_track)
		return ERR_FILE_NOT_FOUND

	var track_sources: Array[String] = []
	for i in range(tracks.size()):
		var track: SongTrackData = tracks[i]
		if track == null:
			push_error("Song contains an empty track resource at index %d." % i)
			return ERR_INVALID_DATA
		if track.instrument < 0 or track.instrument >= INSTRUMENT_NAMES.size():
			push_error("Track %d has an invalid instrument index: %d" % [i, track.instrument])
			return ERR_INVALID_DATA
		var track_source := _resolved_file_path(track.audio_file)
		if track_source.is_empty() or not FileAccess.file_exists(track_source):
			push_error("Required track audio file is missing: %s" % track.audio_file)
			return ERR_FILE_NOT_FOUND
		track_sources.append(track_source)

	var writer := ZIPPacker.new()
	var err := writer.open(path)
	if err != OK:
		return err

	# Keep the original basename when possible, but make duplicate basenames
	# unique so that separate audio files cannot overwrite one another in the ZIP.
	var used_entries: Dictionary = {}
	var midi_entry := _unique_zip_entry_name(midi_source, "midi", used_entries)
	var click_entry := _unique_zip_entry_name(click_source, "click", used_entries)
	var json_dict: Dictionary = {
		&"title": title,
		&"sub_title": sub_title,
		&"artist": artist,
		&"genre": genre,
		&"source": source,
		&"description": description,
		&"license": license,
		&"attribution": attribution,
		&"scale_fudge_factor": scale_fudge_factor,
		&"lead_in_measures": lead_in_measures,
		&"playable_measures": playable_measures,
		&"checkpoints": checkpoints,
		&"bpm_fix": bpm_fix,
		&"fixed_bpm": fixed_bpm,
		&"midi_filename": midi_entry,
		&"click_track_filename": click_entry,
		&"tracks": [],
	}

	err = _pack_file(writer, midi_entry, midi_source)
	if err != OK:
		writer.close()
		return err
	err = _pack_file(writer, click_entry, click_source)
	if err != OK:
		writer.close()
		return err

	var optional_files := {
		"preview_filename": [preview_audio, "preview"],
		"selection_filename": [selection_audio, "selection"],
		"cover_filename": [cover_art, "cover"],
	}
	for json_key: String in optional_files:
		var source_path := _resolved_file_path(str(optional_files[json_key][0]))
		if source_path.is_empty() or not FileAccess.file_exists(source_path):
			continue
		var entry_name := _unique_zip_entry_name(source_path, str(optional_files[json_key][1]), used_entries)
		json_dict[json_key] = entry_name
		err = _pack_file(writer, entry_name, source_path)
		if err != OK:
			writer.close()
			return err

	for i in range(tracks.size()):
		var track: SongTrackData = tracks[i]
		var track_entry := _unique_zip_entry_name(track_sources[i], "track_%d" % i, used_entries)
		var track_dict: Dictionary = {
			&"midi_track_name": track.midi_track_name,
			&"instrument": INSTRUMENT_NAMES[track.instrument],
			&"inactive_db": track.inactive_volume,
			&"audio_file": track_entry,
		}
		json_dict[&"tracks"].append(track_dict)

		err = _pack_file(writer, track_entry, track_sources[i])
		if err != OK:
			writer.close()
			return err

	var json_bytes := JSON.stringify(json_dict).to_utf8_buffer()
	err = _pack_buffer(writer, "song.json", json_bytes)
	if err != OK:
		writer.close()
		return err

	return writer.close()


func _resolved_file_path(path: String) -> String:
	if path.is_empty():
		return ""
	return ResourceUID.ensure_path(path)


func _unique_zip_entry_name(source_path: String, prefix: String, used_entries: Dictionary) -> String:
	var base_name := source_path.get_file()
	if base_name.is_empty():
		return ""

	var entry_name := base_name
	if used_entries.has(entry_name):
		entry_name = "%s_%s" % [prefix, base_name]
	var suffix := 1
	while used_entries.has(entry_name):
		entry_name = "%s_%d_%s" % [prefix, suffix, base_name]
		suffix += 1
	used_entries[entry_name] = true
	return entry_name


func _pack_file(writer: ZIPPacker, zip_entry_name: String, source_path: String) -> Error:
	var file := FileAccess.open(source_path, FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()

	var bytes := file.get_buffer(file.get_length())
	var read_err := file.get_error()
	file.close()
	if read_err != OK and read_err != ERR_FILE_EOF:
		return read_err

	return _pack_buffer(writer, zip_entry_name, bytes)


func _pack_buffer(writer: ZIPPacker, zip_entry_name: String, bytes: PackedByteArray) -> Error:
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


## Imports a song archive into [param destination_dir]/<song name>/.
##
## Standalone songs go in [constant DEFAULT_SONG_DIRECTORY]. Songs that belong
## to a pack should pass the pack's folder so they are stored inside it.
static func import_zip(path: String, destination_dir: String = DEFAULT_SONG_DIRECTORY) -> SongData:
	const SONG_JSON_FILENAME := "song.json"

	_s_err = OK
	if path.is_empty() or not FileAccess.file_exists(path):
		_s_err = ERR_FILE_NOT_FOUND
		return null

	var song_name := path.get_file().get_basename().validate_filename()
	if song_name.is_empty():
		song_name = "ImportedSong"
	if destination_dir.is_empty():
		_s_err = ERR_INVALID_PARAMETER
		return null
	var folder_path := destination_dir.path_join(song_name)

	var reader := ZIPReader.new()
	var err := reader.open(path)
	if err != OK:
		_s_err = err
		return null

	if DirAccess.dir_exists_absolute(folder_path):
		push_error("Song folder already exists: %s" % folder_path)
		reader.close()
		_s_err = ERR_ALREADY_EXISTS
		return null

	err = DirAccess.make_dir_recursive_absolute(folder_path)
	if err != OK:
		reader.close()
		_s_err = err
		return null

	if not reader.file_exists(SONG_JSON_FILENAME):
		push_error("Song archive has no song.json file.")
		reader.close()
		_s_err = ERR_FILE_NOT_FOUND
		return null

	var json_string := reader.read_file(SONG_JSON_FILENAME).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(json_string)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid song manifest!")
		reader.close()
		_s_err = ERR_PARSE_ERROR
		return null

	var data: Dictionary = parsed
	var song := SongData.new()
	song.title = str(data.get("title", "Unknown Song"))
	song.sub_title = str(data.get("sub_title", ""))
	song.artist = str(data.get("artist", "Unknown Artist"))
	song.genre = str(data.get("genre", "Unknown Genre"))
	song.source = str(data.get("source", "Unknown Source"))
	song.description = str(data.get("description", ""))
	song.license = str(data.get("license", ""))
	song.attribution = str(data.get("attribution", ""))
	song.scale_fudge_factor = float(data.get("scale_fudge_factor", 1.0))
	song.lead_in_measures = int(data.get("lead_in_measures", 4))
	song.playable_measures = int(data.get("playable_measures", 100))
	song.bpm_fix = bool(data.get("bpm_fix", false))
	song.fixed_bpm = float(data.get("fixed_bpm", 120.0))

	var midi_archive_entry := str(data.get("midi_filename", "")).strip_edges()
	var midi_local_name := midi_archive_entry.get_file()
	if midi_archive_entry.is_empty() or midi_local_name.is_empty():
		reader.close()
		_s_err = ERR_INVALID_DATA
		return null
	err = _extract_file(reader, midi_archive_entry, folder_path, midi_local_name)
	if err != OK:
		reader.close()
		_s_err = err
		return null
	song.midi_file = folder_path.path_join(midi_local_name)

	var click_archive_entry := str(data.get("click_track_filename", "")).strip_edges()
	var click_local_name := click_archive_entry.get_file()
	if click_archive_entry.is_empty() or click_local_name.is_empty():
		reader.close()
		_s_err = ERR_INVALID_DATA
		return null
	err = _extract_file(reader, click_archive_entry, folder_path, click_local_name)
	if err != OK:
		reader.close()
		_s_err = err
		return null
	song.click_track = folder_path.path_join(click_local_name)

	var optional_entries := {
		"cover_filename": "cover_art",
		"preview_filename": "preview_audio",
		"selection_filename": "selection_audio",
	}
	for manifest_key: String in optional_entries:
		var archive_entry := str(data.get(manifest_key, "")).strip_edges()
		if archive_entry.is_empty():
			continue
		var local_name := archive_entry.get_file()
		if local_name.is_empty():
			reader.close()
			_s_err = ERR_INVALID_DATA
			return null
		err = _extract_file(reader, archive_entry, folder_path, local_name)
		if err != OK:
			reader.close()
			_s_err = err
			return null
		match str(optional_entries[manifest_key]):
			"cover_art":
				song.cover_art = folder_path.path_join(local_name)
			"preview_audio":
				song.preview_audio = folder_path.path_join(local_name)
			"selection_audio":
				song.selection_audio = folder_path.path_join(local_name)

	var checkpoints_raw: Variant = data.get("checkpoints", [])
	if not (checkpoints_raw is Array):
		reader.close()
		_s_err = ERR_INVALID_DATA
		return null
	song.checkpoints.clear()
	for checkpoint in checkpoints_raw:
		song.checkpoints.append(int(checkpoint))

	var tracks_raw: Variant = data.get("tracks", [])
	if not (tracks_raw is Array):
		reader.close()
		_s_err = ERR_INVALID_DATA
		return null
	song.tracks.clear()
	for track_item in tracks_raw:
		if typeof(track_item) != TYPE_DICTIONARY:
			reader.close()
			_s_err = ERR_INVALID_DATA
			return null
		var track_data: Dictionary = track_item
		var track_archive_entry := str(track_data.get("audio_file", "")).strip_edges()
		var track_local_name := track_archive_entry.get_file()
		if track_archive_entry.is_empty() or track_local_name.is_empty():
			reader.close()
			_s_err = ERR_INVALID_DATA
			return null
		err = _extract_file(reader, track_archive_entry, folder_path, track_local_name)
		if err != OK:
			reader.close()
			_s_err = err
			return null

		var instrument_index := INSTRUMENT_NAMES.find(str(track_data.get("instrument", "")))
		if instrument_index == -1:
			reader.close()
			_s_err = ERR_INVALID_DATA
			return null

		var track := SongTrackData.new()
		track.midi_track_name = str(track_data.get("midi_track_name", ""))
		track.audio_file = folder_path.path_join(track_local_name)
		track.inactive_volume = float(track_data.get("inactive_db", 0.0))
		track.instrument = instrument_index
		song.tracks.append(track)

	err = reader.close()
	if err != OK:
		_s_err = err
		return null

	var resource_save_path := folder_path.path_join(song_name + ".tres")
	err = ResourceSaver.save(song, resource_save_path)
	if err != OK:
		_s_err = err
		return null

	_s_err = OK
	return song


static func _extract_file(reader: ZIPReader, archive_filename: String, destination: String, output_filename: String = "") -> Error:
	if archive_filename.is_empty() or not reader.file_exists(archive_filename):
		return ERR_FILE_NOT_FOUND

	var safe_filename := output_filename.get_file() if not output_filename.is_empty() else archive_filename.get_file()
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
	return _s_err
