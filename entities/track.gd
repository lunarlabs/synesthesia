class_name SynRoadTrack
extends Node3D

#TODO: fix the color assignments, don't make them fullbright (keep ps4/CroCru or use ps2 theme??)
static var INSTRUMENTS = [
	["Drums", Color(0.8, 0.1, 1), "uid://bx04vawou1p2o", "uid://df7ktpfc0138r"],
	["Bass", Color(0.129, 0.25, 1), "uid://dmfgawpqalfv3", "uid://5eckf16aom68"],
	["Guitar", Color(1, 0.1, 0.1), "uid://bihm6tbkft235", "uid://blo3f5i3du2be"],
	["Synth", Color(1, .8, .1), "uid://d01i5nlpc34dy", "uid://dejfmhnsg1apo"],
	["Vocals", Color(0.1, 1, 0.2), "uid://bdeui16xuol6", "uid://s6chkmd0dlc4"],
	["FX", Color(0.1, .9, 1), "uid://dym0vwrypvoco", "uid://crgfai6mje0ig"],
]
const MISBLAST_SCENE: PackedScene = preload("res://entities/misblast.tscn")
const BLASTING_VOLUME = -3.0
const UNFOCUSED_VOLUME = -6.0
const MUTED_VOLUME = -80.0
const CHUNK_LOAD_RANGE_FORWARD = 3
const CHUNK_UNLOAD_RANGE_BEHIND = 2
const STANDARD_LENGTH_PER_BEAT = 4.0
const BEATS_PER_MEASURE = 4.0
var song_node: SynRoadSong
var conductor
var track_index: int = -1
var track_data: GameplayTrackData
var lane_tint: Color
var audio_file: String
var instrument: int
var instrument_note_material: Material
var instrument_ghost_material: Material
var length_per_beat: float = STANDARD_LENGTH_PER_BEAT
var note_nodes: Array[SynRoadNote] = []
var measure_nodes: Array[Node3D]
var chunks: Array[Node3D] = []
var furthest_chunk_loaded := -1
var reset_measure: int = 0
var marker_measure_index: int = 0
var current_phrase_index: int = 0
var phrase_notes_blasted: int = 0
var blasting_phrase: bool = false
var last_activated_phrase_idx: int = -1
var next_note_idx_per_lane: Array[int] = [0, 0, 0, ] # Track which note we're processing next in each lane
var next_note_idx := 0 # Track which note we're processing next in autoblast
var _active_track := false
var _pfx_tween: Tween
var activated_in_barrier: bool
var is_active: bool:
	get: return _active_track

var phrase_score_value: int:
	get:
		if current_phrase_index < track_data.phrase_note_counts.size():
			return track_data.phrase_note_counts[current_phrase_index]
		return 0

var phrase_start_measure: int:
	get:
		if current_phrase_index < track_data.phrase_starts.size():
			return track_data.phrase_starts[current_phrase_index]
		return 0

# TODO: Replace all calls to asp with calls to song node's synchronized audio player
@onready var miss_sound = $MissSound as AudioStreamPlayer
@onready var marker = $Marker as Node3D
@onready var pfx = $Whoosh as GPUParticles3D
@onready var _phrase_line = $PhraseLine as MeshInstance3D
var rails: MultiMeshInstance3D
var lo_rez: MultiMeshInstance3D
var vol_dB: float:
	get:
		return song_node.get_track_volume(track_index)

signal started_phrase(phrase_score_value: int, start_measure: int, measure_count: int)
signal track_activated(phrase_score_value: int, start_measure: int)
signal streak_broken
signal inactive_phrase_missed()
signal active_phrase_missed(phrase_score_value: int)
signal note_hit(timing: float, is_phrase_note: bool)

func _enter_tree():
	rails = get_node("Rails") as MultiMeshInstance3D
	lane_tint = INSTRUMENTS[instrument][1] as Color
	var rail_material = StandardMaterial3D.new()
	rail_material.albedo_color = lane_tint
	rail_material.emission_enabled = true
	rail_material.emission = lane_tint
	rail_material.emission_energy_multiplier = 2.5
	rail_material.roughness = 0.34
	instrument_note_material = load(INSTRUMENTS[instrument][2]) as Material
	instrument_ghost_material = load(INSTRUMENTS[instrument][3]) as Material
	rails.material_override = rail_material
	song_node = get_parent() as SynRoadSong
	conductor = song_node.get_node("Conductor")
	print("track %d instantiating rails" % track_index)
	rails.multimesh.instance_count = song_node.total_measures * 2
	length_per_beat = song_node.length_per_beat
	chunks.resize(song_node.manager_node.chunk_count)
	measure_nodes.resize(song_node.total_measures)
	note_nodes.resize(track_data.note_map.keys().size())
	for i in range(song_node.total_measures * 2):
		var rail_transform = Transform3D.IDENTITY
		@warning_ignore("integer_division")
		var z_pos = - (BEATS_PER_MEASURE * length_per_beat) * (int(i / 2) + 0.5)
		var x_pos = 1.1 if i % 2 == 0 else -1.1
		rail_transform.origin = Vector3(x_pos, -0.25, z_pos)
		var scale_z = length_per_beat / STANDARD_LENGTH_PER_BEAT
		rail_transform.basis = rail_transform.basis.scaled(Vector3(1.0, 1.0, scale_z))
		rails.multimesh.set_instance_transform(i, rail_transform)

	lo_rez = get_node("PlanarTrack") as MultiMeshInstance3D
	lo_rez.multimesh.instance_count = track_data.phrase_starts.size()
	for i in range(track_data.phrase_starts.size()):
		var plane_transform := Transform3D.IDENTITY
		@warning_ignore("integer_division")
		var z_scale = length_per_beat / STANDARD_LENGTH_PER_BEAT
		plane_transform.basis = plane_transform.basis.scaled(Vector3(1., 1., z_scale))
		var z_pos = - (BEATS_PER_MEASURE * length_per_beat) * (track_data.phrase_starts[i] + 0.5)
		plane_transform.origin = Vector3(0., 0., z_pos)
		lo_rez.multimesh.set_instance_transform(i, plane_transform)

func _ready():
	# Cache materials once at track level instead of loading in each chunk
	pfx.process_material.color = lane_tint
	marker.position.x = track_data.phrase_marker_positions[0].x
	marker.position.z = track_data.phrase_marker_positions[0].y
	song_node._update_track_marker_cache(track_index, track_data.phrase_starts[0])
	reset_measure = track_data.phrase_starts[0]

@warning_ignore("unused_parameter")
func _process(delta: float):
	var current_time = conductor.time_elapsed
#	marker.position.y = lerp(1.2, 1.7, fmod(conductor.current_beat, 1))

	if song_node.lead_in_measures >= 0 or song_node.finished:
		return
	if not song_node.manager_node.autoblast:
		_process_manual(current_time)
	else:
		_process_autoblast(current_time)

func _process_manual(current_time: float):
	for lane_index in range(3):
		var lane_notes = track_data.lane_notes[lane_index]
		var next_lane_note_idx = next_note_idx_per_lane[lane_index]
		if next_lane_note_idx >= lane_notes.size():
			continue
		var note_idx = lane_notes[next_lane_note_idx]
		var note_time = _get_note_time(note_idx)
		if conductor.current_measure < reset_measure and current_time > note_time:
			# Track hasn't been reset yet, but we've passed the note. Just advance the index.
			next_note_idx_per_lane[lane_index] += 1
		elif (!is_active) and current_time > note_time:
			# Track is not active, but we've passed the note. Mark as missed and mute the track.
			next_note_idx_per_lane[lane_index] += 1
			if song_node.get_track_volume(track_index) != MUTED_VOLUME:
				song_node.change_track_volume(track_index, MUTED_VOLUME)
			# TODO: See if the passed note was the first note in the phrase
			# and signal inactive_phrase_missed if it was
			# WARN: The 'in' operator performs a linear search (O(N)) on the PackedInt32Array. Execution time scales linearly with phrase size. In a hot loop or every frame, this causes variable CPU load.
			if current_phrase_index < track_data.phrase_starts.size() \
			and note_idx >= track_data.phrase_note_indices[current_phrase_index][0]:
				_advance_phrase()
				inactive_phrase_missed.emit()

		elif is_active and current_time > note_time + song_node.manager_node.miss_window:
			# We're past the hit window, should be a miss but check if it was already blasted
			var note_node = note_nodes[note_idx] as SynRoadNote
			next_note_idx_per_lane[lane_index] += 1
			if note_node and note_node.blasted:
				# Blasted but the index didn't advance. We're done.
				continue
			if song_node.get_track_volume(track_index) != MUTED_VOLUME:
				song_node.change_track_volume(track_index, MUTED_VOLUME)
			# WARN: The 'in' operator performs a linear search (O(N)) on the PackedInt32Array. Execution time scales linearly with phrase size. In a hot loop or every frame, this causes variable CPU load.
			if current_phrase_index < track_data.phrase_note_indices.size() \
			and note_idx >= track_data.phrase_first_note_indices[current_phrase_index] \
			and note_idx <= track_data.phrase_last_note_indices[current_phrase_index]:
				blasting_phrase = false
				active_phrase_missed.emit(track_data.phrase_note_counts[current_phrase_index])
				streak_broken.emit()
				_advance_phrase()

func _process_autoblast(current_time: float):
	if is_active:
		# Process notes in time order
		while next_note_idx < track_data.note_times.size():
			var note_time = track_data.note_times[next_note_idx]
			
			# If the note is in the future, we're done for now
			if note_time > current_time:
				break
				
			# Process current note
			var note_idx = next_note_idx
			
			# Check if note is part of current active phrase and blast if so
			if current_phrase_index < track_data.phrase_note_indices.size():
				# WARN: Linear search O(N) inside a while loop. This compounds the cost significantly if multiple notes are processed in one frame.
				if note_idx >= track_data.phrase_first_note_indices[current_phrase_index] \
				and note_idx <= track_data.phrase_last_note_indices[current_phrase_index]:
					var note_node = note_nodes[note_idx] as SynRoadNote
					if !note_node.blasted:
						var lane = track_data.note_map.values()[note_idx]
						song_node._targets[lane].flash()
						note_node.blast(true)
						song_node.change_track_volume(track_index, BLASTING_VOLUME)
						phrase_notes_blasted += 1
						
						# Start phrase logic
						if !blasting_phrase:
							started_phrase.emit(
								track_data.phrase_note_counts[current_phrase_index],
								track_data.phrase_starts[current_phrase_index],
								track_data.phrase_lengths[current_phrase_index]
							)
							blasting_phrase = true
							song_node._update_closest_track_marker_cache()
#							print("Track %d started phrase %d (blasted note idx %d)" % [track_index, current_phrase_index, note_idx])
							marker.hide()
						# WARN: Emitting this signal triggers UI text updates in song.gd (_on_note_hit). Updating text meshes is expensive. Doing this inside a loop for multiple notes in the same frame will cause significant frame time spikes (stutter).
						note_hit.emit(0.0, true) # perfect timing
			
			next_note_idx += 1
			
		# Check for phrase completion
		if blasting_phrase and current_phrase_index < track_data.phrase_note_counts.size():
			if phrase_notes_blasted >= track_data.phrase_note_counts[current_phrase_index]:
#				print("Track %d completed phrase %d (notes: %d/%d)" % [track_index, current_phrase_index, phrase_notes_blasted, track_data.phrase_note_counts[current_phrase_index]])
				activate(current_phrase_index)
				phrase_notes_blasted = 0
				blasting_phrase = false
	else:
		# Inactive track in autoblast mode
		while next_note_idx < track_data.note_times.size():
			var note_time = track_data.note_times[next_note_idx]
			
			# If the note is in the future, we're done for now
			if note_time > current_time:
				break

			var note_idx = next_note_idx
			
			if conductor.current_measure < reset_measure:
				# Track hasn't been reset yet, but we've passed the note. Just advance the index.
				next_note_idx += 1
			else:
				# Track is not active, but we've passed the note. Mute the track.
				if song_node.get_track_volume(track_index) != MUTED_VOLUME \
				and not song_node.manager_node.suppressed_measure_mask[conductor.current_measure]:
					song_node.change_track_volume(track_index, MUTED_VOLUME)
				
				# See if the passed note was the first note in the phrase
				# and signal inactive_phrase_missed if it was
				if current_phrase_index < track_data.phrase_starts.size() \
				and not track_data.phrase_note_indices[current_phrase_index].is_empty() \
				and note_idx >= track_data.phrase_note_indices[current_phrase_index][0]:
					_advance_phrase()
					inactive_phrase_missed.emit()
				
				next_note_idx += 1

func try_blast(lane_index: int, specific_time: float = -1.0):
	var current_time = specific_time if specific_time >= 0.0 else conductor.time_elapsed
	var lane_note_index = next_note_idx_per_lane[lane_index]
	if conductor.current_measure >= reset_measure - 1:
		if lane_note_index >= track_data.lane_notes[lane_index].size():
			_misblast(conductor.current_beat, lane_index)
			if blasting_phrase:
				phrase_notes_blasted = 0
				song_node.change_track_volume(track_index, MUTED_VOLUME)
				blasting_phrase = false
				active_phrase_missed.emit(track_data.phrase_note_counts[current_phrase_index])
				streak_broken.emit()
				_advance_phrase()
			return
		var target_note_index = track_data.lane_notes[lane_index][lane_note_index]
		var target_note_time = _get_note_time(target_note_index)
		var time_offset = (target_note_time - current_time)
		if abs(time_offset) <= song_node.manager_node.hit_window:
			var note_node = note_nodes[target_note_index] as SynRoadNote
			if note_node.blasted:
				return # Don't double-blast
			next_note_idx_per_lane[lane_index] += 1
			note_node.blast(true)
			song_node.change_track_volume(track_index, BLASTING_VOLUME)
			if current_phrase_index >= track_data.phrase_note_indices.size():
				note_hit.emit(time_offset, false)
				return
			var is_phrase_note = phrase_notes_blasted < track_data.phrase_note_indices[current_phrase_index].size() \
				and target_note_index == track_data.phrase_note_indices[current_phrase_index][phrase_notes_blasted]
			if is_phrase_note:
				if !blasting_phrase:
					started_phrase.emit(
						track_data.phrase_note_counts[current_phrase_index],
						track_data.phrase_starts[current_phrase_index],
						track_data.phrase_lengths[current_phrase_index]
					)
					blasting_phrase = true
					song_node._update_closest_track_marker_cache()
					marker.hide()
			note_hit.emit(time_offset, is_phrase_note)
			if is_phrase_note:
				phrase_notes_blasted += 1
				if phrase_notes_blasted >= track_data.phrase_note_counts[current_phrase_index]:
					activate(current_phrase_index)
					phrase_notes_blasted = 0
					blasting_phrase = false
					marker.visible = song_node.show_phrase_highlights
		elif conductor.current_measure >= reset_measure:
			_misblast(conductor.current_beat, lane_index)
			if blasting_phrase:
				phrase_notes_blasted = 0
				song_node.change_track_volume(track_index, MUTED_VOLUME)
				blasting_phrase = false
				active_phrase_missed.emit(track_data.phrase_note_counts[current_phrase_index])
				streak_broken.emit()
				_advance_phrase()

func _advance_phrase():
	if current_phrase_index >= 0 and current_phrase_index < track_data.phrase_lengths.size():
		# unmark previous phrase
		for i in range(track_data.phrase_lengths[current_phrase_index]):
			var measure = track_data.phrase_starts[current_phrase_index] + i
			if measure_nodes[measure]:
				var cube = measure_nodes[measure].get_node("track_geometry").get_node("Cube")
				cube.set_instance_shader_parameter("phrase", false)
		for i in track_data.phrase_note_indices[current_phrase_index]:
			var note = note_nodes[i]
			if note:
				note.set_phrase_note(false)
	phrase_notes_blasted = 0
	if current_phrase_index >= track_data.phrase_starts.size():
		# no more phrases
		move_marker(-1)
		return

	while (
	current_phrase_index < track_data.phrase_starts.size()
	and (conductor.current_measure > track_data.phrase_starts[current_phrase_index]
	or track_data.phrase_starts[current_phrase_index] < reset_measure)
	):
		# if we're past the measure the phrase starts on, keep going forward
		current_phrase_index += 1

	if current_phrase_index >= track_data.phrase_starts.size():
		move_marker(-1)
		return

	var first_note_index = track_data.phrase_note_indices[current_phrase_index][0]
	if conductor.time_elapsed > track_data.note_times[first_note_index]:
		# if we've passed the first note in the measure, move to next.
		current_phrase_index += 1

	if current_phrase_index >= track_data.phrase_starts.size():
		# Let's do the bounds check again!
		move_marker(-1)
		return


	if marker_measure_index != -1 and marker_measure_index < current_phrase_index:
		marker_measure_index = current_phrase_index
		move_marker(marker_measure_index)

	for i in range(track_data.phrase_lengths[current_phrase_index]):
		var measure = track_data.phrase_starts[current_phrase_index] + i
		var measure_node = measure_nodes[measure]
		if measure_node:
			var cube = measure_node.get_node("track_geometry").get_node("Cube")
			cube.set_instance_shader_parameter("phrase", true)
	for i in track_data.phrase_note_indices[current_phrase_index]:
		var note = note_nodes[i]
		if note and is_active:
			note.set_phrase_note(true)
	_build_phrase_line()

func get_measure_index_after(measure_num: int) -> int:
	for i in range(current_phrase_index, track_data.phrase_starts.size()):
		if track_data.phrase_starts[i] > measure_num:
			return i
	return -1

func get_note_count_in_measure(measure_num: int) -> int:
	if track_data.measure_note_counts.has(measure_num):
		return track_data.measure_note_counts[measure_num]
	return 0

func get_phrase_first_note_time(measure: int) -> float:
	if current_phrase_index >= track_data.phrase_starts.size():
		return -1.0
	if track_data.phrase_starts[current_phrase_index] != measure:
		return -1.0
	var first_note_idx = track_data.phrase_first_note_indices[current_phrase_index]
	if first_note_idx < 0:
		return -1.0
	return track_data.note_times[first_note_idx]

func move_marker(measure_index: int):
	if measure_index < 0 or measure_index >= track_data.phrase_marker_positions.size():
		song_node._update_track_marker_cache(track_index, -1)
		marker.hide()
		return
	marker.position.x = track_data.phrase_marker_positions[measure_index].x
	marker.position.z = track_data.phrase_marker_positions[measure_index].y
	marker_measure_index = measure_index
	# tell the song node to update its marker cache with the actual measure number
	song_node._update_track_marker_cache(track_index, track_data.phrase_starts[marker_measure_index])

func marker_measure() -> int:
	if marker_measure_index < 0 or marker_measure_index >= track_data.phrase_starts.size():
		return -1
	return track_data.phrase_starts[marker_measure_index]

func set_active(active: bool):
	_active_track = active
	rails.visible = active
	if current_phrase_index < track_data.phrase_starts.size():
		for i in track_data.phrase_note_indices[current_phrase_index]:
			var note = note_nodes[i]
			if note:
				note.set_phrase_note(active)
	if !active:
		if blasting_phrase:
			blasting_phrase = false
			phrase_notes_blasted = 0
#			print("  Track %d: Deactivating while blasting phrase, breaking streak" % track_index)
			active_phrase_missed.emit(track_data.phrase_note_counts[current_phrase_index])
			streak_broken.emit()
			_advance_phrase()
	if not active and song_node.get_track_volume(track_index) != MUTED_VOLUME:
		song_node.change_track_volume(track_index, UNFOCUSED_VOLUME)
	# When becoming active, update to the current phrase if not in reset countdown
	if active:
		_advance_phrase()
		_build_phrase_line()
		if song_node.manager_node.autoblast:
			_sync_autoblast_state()
	else:
		_build_phrase_line()

func _sync_autoblast_state():
	var current_time = conductor.time_elapsed
	while next_note_idx < track_data.note_times.size() and track_data.note_times[next_note_idx] < current_time:
		next_note_idx += 1
#	print("Track %d synced autoblast state. Next note idx: %d, Time: %.2f" % [track_index, next_note_idx, current_time])
func _get_note_time(note_index: int) -> float:
	return track_data.note_times[note_index]

func _get_note_lane(note_index: int):
	var beat = track_data.note_map.keys()[note_index]
	return track_data.note_map[beat]

func _get_global_next_note_idx() -> int:
	if song_node.manager_node.autoblast:
		return next_note_idx

	var earliest_global_idx = -1

	for lane_index in range(3):
		var local_lane_idx = next_note_idx_per_lane[lane_index]
		var lane_notes = track_data.lane_notes[lane_index]
		if local_lane_idx < lane_notes.size():
			var global_note_idx = lane_notes[local_lane_idx]
			if earliest_global_idx == -1 or global_note_idx < earliest_global_idx:
				earliest_global_idx = global_note_idx

	return earliest_global_idx

func activate(phrase_idx: int):
	print("  Track %d: Activating phrase at measure %d" % [track_index, track_data.phrase_starts[phrase_idx]])
	activated_in_barrier = song_node.in_barrier_area
	last_activated_phrase_idx = phrase_idx
	var phrase_end_measure = track_data.phrase_starts[phrase_idx] + track_data.phrase_lengths[phrase_idx] - 1
	reset_measure = track_data.phrase_next_measures[phrase_idx]
	blasting_phrase = false
	song_node.change_track_volume(track_index, UNFOCUSED_VOLUME)
	track_activated.emit(
		track_data.phrase_note_counts[phrase_idx],
		phrase_end_measure
	)
	play_pfx(reset_measure)
	if reset_measure < song_node.total_measures:
		print("  Track %d: Reset measure is %d" % [track_index, reset_measure])
	else:
		print("  Track %d: No reset measure, activating until end of song" % track_index)
	var activation_end_measure = reset_measure if reset_measure != -1 else song_node.total_measures
	for i in range(phrase_end_measure, activation_end_measure):
		if measure_nodes[i]:
			var cube = measure_nodes[i].get_node("track_geometry").get_node("Cube")
			cube.hide()
#		if i in track_data.notes_in_measure.keys():
#			for j in track_data.notes_in_measure[i]:
#				if note_nodes[j]:
#					note_nodes[j].blast(false)
	phrase_notes_blasted = 0
	_advance_phrase()

func play_pfx(end_measure: int):
	if _pfx_tween:
		_pfx_tween.kill()
	var next_note: Array = [track_data.phrase_last_note_indices[last_activated_phrase_idx] + 1] # for pass-by-reference
	pfx.position.z = song_node.playhead.position.z - 0.5
	# calculate the tween duration
	var speed = (length_per_beat / song_node.seconds_per_beat) * 4.
	var destination = - (BEATS_PER_MEASURE * length_per_beat) * end_measure
	var distance = abs(destination - pfx.position.z)
	var duration = distance / speed

	lo_rez.show()
	pfx.emitting = true
	_pfx_tween = create_tween()
	_pfx_tween.tween_method(_pfx_process.bind(next_note), pfx.position.z, destination, duration)
	_pfx_tween.tween_callback(func(): pfx.emitting = false)
	_pfx_tween.tween_callback(func(): lo_rez.hide())

func _pfx_process(z: float, next_idx: Array):
	pfx.position.z = z
	lo_rez.set_instance_shader_parameter("z_limit", z)
	if next_idx[0] > -1 \
	and next_idx[0] < track_data.note_positions.size() \
	and track_data.note_positions[next_idx[0]].y > z + 0.2:
		var note = note_nodes[next_idx[0]] as SynRoadNote
		if note:
			note.blast(false)
		next_idx[0] += 1

func restore_barrier_activation(phrase_idx: int) -> void:
	if not track_data.barrier_cached_next_measures.has(phrase_idx):
		return
	var original_next = track_data.barrier_cached_next_measures[phrase_idx]
	var current_reset = reset_measure
	if original_next <= current_reset:
		return # Nothing to extend
	reset_measure = original_next
	play_pfx(reset_measure)
	# Extend activation: hide geometry and auto-blast notes from current_reset to original_next
	for i in range(current_reset, original_next):
		if i < measure_nodes.size() and measure_nodes[i]:
			var cube = measure_nodes[i].get_node("track_geometry").get_node("Cube")
			cube.hide()
#		if i in track_data.notes_in_measure.keys():
#			for j in track_data.notes_in_measure[i]:
#				if j < note_nodes.size() and note_nodes[j]:
#					note_nodes[j].blast(true)
	_advance_phrase()

func measure_is_unactivated(measure: int) -> bool:
	return measure >= reset_measure and measure in track_data.phrase_starts

func current_measure_is_unactivated() -> bool:
	return measure_is_unactivated(conductor.current_measure)

func _misblast(beat_position: float, lane_index: int):
	miss_sound.play()
	song_node.change_track_volume(track_index, MUTED_VOLUME)
	var misblast = MISBLAST_SCENE.instantiate() as Node3D
	misblast.position.z = - (beat_position * length_per_beat)
	misblast.position.x = (lane_index - 1) * 0.6
	add_child(misblast)

func _build_phrase_line():
	if not _phrase_line:
		return

	if not is_active \
		or current_phrase_index >= track_data.phrase_note_indices.size() \
		or track_data.phrase_note_indices[current_phrase_index].size() < 2:
			if _phrase_line.mesh is ImmediateMesh:
				_phrase_line.mesh.clear_surfaces()
			else:
				_phrase_line.mesh = null
			return

	var im := _phrase_line.mesh as ImmediateMesh
	if not im:
		im = ImmediateMesh.new()
		_phrase_line.mesh = im
	im.clear_surfaces()

	im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, _phrase_line.material_override)

	var note_indices = track_data.phrase_note_indices[current_phrase_index]
	for note_idx in note_indices:
		var pos = track_data.note_positions[note_idx]
#		print(str(pos))
		im.surface_add_vertex(Vector3(pos.x, 0.00, pos.y))

	im.surface_end()

class GameplayTrackData:
	## A map of the notes on the track. The key is its beat, the value is its lane.
	var note_map: Dictionary[float, int] = {}
	## An array of the note's times, in seconds.
	var note_times: PackedFloat32Array = []
	## An array of the note node positions in 3D space. The Y-value corresponds to Z-position in world-space
	var note_positions: PackedVector2Array = [] # Y-value here is Z-position in world space
	var lane_notes: Array = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
	var notes_in_measure: Dictionary[int, PackedInt32Array] = {}
	var measure_note_counts: Dictionary[int, int] = {}
	var measures_in_chunks: Array[PackedInt32Array] = []
	# For phrases, keys will be the starting measure number
	## An index of phrase starting measures.
	var phrase_starts: PackedInt32Array = []
	## Lengths of phrases, in measures.
	var phrase_lengths: PackedInt32Array = []
	## The note indices in a phrase
	var phrase_note_indices: Array[PackedInt32Array] = []
	var phrase_note_counts: PackedInt32Array = []
	var phrase_marker_positions: PackedVector2Array = []
	var phrase_activation_lengths: PackedInt32Array = []
	var phrase_next_measures: PackedInt32Array = []
	var phrase_first_note_indices: PackedInt32Array = []
	var phrase_last_note_indices: PackedInt32Array = []
	## Original (uncapped) phrase_next_measures for phrases in barrier streak zones.
	## Key: phrase index, Value: original next measure
	var barrier_cached_next_measures: Dictionary[int, int] = {}
