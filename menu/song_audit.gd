extends Control

const PAK_QUERY = """SELECT "folder_id", "pak_name", "title", "sub_title"
FROM "v_song_select"
ORDER BY "pak_sort" COLLATE NOCASE ASC, "sort_key" COLLATE NOCASE ASC;"""
const CATALOG_MENU = 0

const DIFFICULTY_LEVELS = [96, 102, 108, 114] # MIDI note offsets for Easy, Medium, Hard, Expert

var root
var track_buttons: Array[Button] = []
@onready var track_button_group: ButtonGroup = %AllTracksButton.button_group
@onready var difficulty_button_group: ButtonGroup = %BeginnerButton.button_group
var difficulty_buttons: Dictionary = {}

var current_song_folder_id: String
var current_song_data: SongData
var current_song_ddi: Array
var current_difficulty_ddi: Dictionary
var current_difficulty: int = 96
var current_inst_layout: String

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	await get_tree().process_frame
	Transition.play_menu_track(Transition.MenuTracks.STATS, 1)
	_rebuild_song_tree()
	await Transition.audio_transition_completed
	Transition.start_transition_out()
	await Transition.animation_completed
	difficulty_buttons[%BeginnerButton] = 96
	difficulty_buttons[%BasicButton   ] = 102
	difficulty_buttons[%AdvancedButton] = 108
	difficulty_buttons[%ExpertButton  ] = 114
	difficulty_button_group.pressed.connect(_on_difficulty_button_group_pressed)
	track_button_group.pressed.connect(_on_track_button_group_pressed)

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass

func _rebuild_song_tree() -> void:
	var db = SessionManager.library_db
	var tree: Tree = %SongTree

	var success = db.query(PAK_QUERY)
	if not success:
		return
	var pak_name := ""
	var branch: TreeItem
	root = tree.create_item()
	for row in db.query_result:
		if row["pak_name"] != pak_name:
			pak_name = row["pak_name"]
			branch = tree.create_item(root)
			branch.set_text(0, pak_name)
			branch.set_selectable(0, false)
		var song_item = tree.create_item(branch)
		var full_name: String = "%s %s" % [row["title"], row["sub_title"]] if row["sub_title"]\
			else row["title"]
		song_item.set_text(0, full_name)
		song_item.set_metadata(0, row["folder_id"])



func _on_catalog_menu_id_pressed(id: int) -> void:
	match id:
		0, 1:
			if id == 1:
				%SongTree.clear()
				SessionManager.close_library_db()
				DirAccess.remove_absolute(SessionManager.LIBRARY_DB_PATH)
			await SongCatalog.scan_for_songs(not SessionManager.library_db_file_exists)
			SessionManager.previous_select_options.clear()
			_rebuild_song_tree()
			SongCatalog.make_menu_structure()

func _on_back_button_pressed() -> void:
	Transition.start_transition_in()
	await Transition.animation_completed
	get_tree().change_scene_to_file("res://menu/song_select.tscn")

func _on_difficulty_button_group_pressed(button: BaseButton):
	current_difficulty = difficulty_buttons[button]
	for row in current_song_ddi:
		if row["difficulty_offset"] == current_difficulty:
			var raw_json = row["details_json"]
			current_difficulty_ddi = JSON.parse_string(raw_json)
			break
	%Graph.change_timing_window(
		current_song_data.lead_in_measures, 
		current_song_data.total_measures,
		current_difficulty_ddi["track_max_phrase_difficulties"].max()
	)
	%Graph.seconds_per_measure = current_song_data.seconds_per_beat * 4
	%Graph.set_track_diffs(current_difficulty_ddi["phrase_raw_difficulties"])
	%Graph.queue_redraw()

func _on_track_button_group_pressed(button: BaseButton):
	pass

func _on_song_tree_item_selected() -> void:
	var selected_item: TreeItem = %SongTree.get_selected()
	if not selected_item:
		return
	current_song_folder_id = selected_item.get_metadata(0)
	var song_file_path = SongCatalog.get_song_file_path(current_song_folder_id)
	current_song_data = load(song_file_path) as SongData
	var song_info = SongCatalog.get_song_info(current_song_folder_id)
	current_song_ddi = SongCatalog.get_detailed_difficulty_info(current_song_folder_id)
	
	current_inst_layout = song_info["inst_layout"]
	var tr_names = _get_instrument_names_of_tracks(current_inst_layout)
	var track_count = current_inst_layout.length()
	if track_buttons.size() > track_count:
		for i in range(track_count, track_buttons.size()):
			track_buttons[i].queue_free()
		track_buttons.resize(track_count)
	elif track_buttons.size() < track_count:
		for i in range(track_buttons.size(), track_count):
			var button = Button.new()
			button.text = tr_names[i]
			button.button_group = track_button_group
			button.toggle_mode = true
			track_buttons.append(button)
			%InstrumentSelect.add_child(button)
	%AllTracksButton.disabled = false
	%AllTracksButton.press()
	
	
	var difficulties: Array[int] = []
	for part in song_info["available_difficulties"].split(",", false):
		var trimmed = part.strip_edges()
		if trimmed.is_valid_int():
			difficulties.append(trimmed.to_int())
	var min_diff = difficulties.min()
	
	var current_diff_button := difficulty_button_group.get_pressed_button()
	for diff in DIFFICULTY_LEVELS:
		var button = difficulty_buttons.find_key(diff)
		button.disabled = not (diff in difficulties)
	%Graph.set_track_colors(current_inst_layout)

	if not current_diff_button or current_diff_button.disabled:
		difficulty_buttons.find_key(min_diff).press()
	else:
		current_diff_button.press()
	
	
	%SongTitleLabel.text = current_song_data.long_title
	%SongArtistLabel.text = current_song_data.artist
	%SongDataLabel.text = current_song_data.genre
	
	print(song_info)

func _get_instrument_names_of_tracks(inst_layout: String) -> PackedStringArray:
	var result: Array[String] = []
	var inst_dict: Dictionary = {}
	var inst_counter: Dictionary = {}
	for inst in ["d", "b", "g", "s", "v", "f"]:
		var count = inst_layout.count(inst)
		if count > 0:
			inst_dict[inst] = count
			if count > 1:
				inst_counter[inst] = 0
	for track in inst_layout.length():
		var tr_name: String
		match inst_layout[track]:
			"d":
				tr_name = tr("INST_DRUMS")
			"b":
				tr_name = tr("INST_BASS")
			"g":
				tr_name = tr("INST_GUITAR")
			"s":
				tr_name = tr("INST_SYNTH")
			"v":
				tr_name = tr("INST_VOCALS")
			"f":
				tr_name = tr("INST_FX")
			_:
				tr_name = "unknown"
		if inst_counter.has(inst_layout[track]):
			inst_counter[inst_layout[track]] += 1
			tr_name += " " + str(inst_counter[inst_layout[track]])
		result.append(tr_name)
	return PackedStringArray(result)
