extends Control

const INSTRUMENTS: Dictionary = {
	"d": Color(0.8, 0.1, 1),
	"b": Color(0.129, 0.25, 1),
	"g": Color(1, 0.1, 0.1),
	"s": Color(1, .8, .1),
	"v": Color(0.1, 1, 0.2),
	"f": Color(0.1, .9, 1),
}

var seconds_per_measure: float = 0.5

var _start_measure: int = 4
var _end_measure: int = 32
var _difficulty_ceil: int = 12

var _chart_margin_top: int = 0
var _chart_margin_left: int = 0
var _chart_margin_bottom: int = 0
var _chart_margin_right: int = 0

var _default_font: Font = ThemeDB.get_project_theme().default_font

var x_ticks: Dictionary = {}
var y_ticks: Dictionary = {}

var _track_colors: PackedColorArray = []
var _track_diffs: Array[PackedFloat32Array] = []

func _ready() -> void:
	_recalc_ticks()

func _draw() -> void:
	var font := _default_font
	var font_size := ThemeDB.fallback_font_size # or your chart font-size constant

	var sample_size := font.get_string_size("12.45", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var measure_title_size := font.get_string_size("MEASURE", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var time_title_size := font.get_string_size("TIME", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var diff_title_size := font.get_string_size("DIFFICULTY", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)

	var margin_left := int(sample_size.x * 2.0 + sample_size.y)
	var margin_top := int(measure_title_size.y * 3.0)
	var margin_right := margin_top
	var margin_bottom := margin_top

	if (
		margin_left != _chart_margin_left
		or margin_top != _chart_margin_top
		or margin_right != _chart_margin_right
		or margin_bottom != _chart_margin_bottom
	):
		_chart_margin_left = margin_left
		_chart_margin_top = margin_top
		_chart_margin_right = margin_right
		_chart_margin_bottom = margin_bottom

	var plot_left := float(_chart_margin_left)
	var plot_right := size.x - float(_chart_margin_right)
	var plot_top := float(_chart_margin_top)
	var plot_bottom := size.y - float(_chart_margin_bottom)
	var plot_width := maxf(plot_right - plot_left, 0.0)
	var plot_center_x := plot_left + plot_width * 0.5

	# Axis titles
	draw_string(
		font,
		Vector2(plot_center_x - measure_title_size.x * 0.5, measure_title_size.y * 1.5),
		"MEASURE",
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size
	)
	draw_string(
		font,
		Vector2(plot_center_x - time_title_size.x * 0.5, size.y - time_title_size.y * 0.5),
		"TIME",
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size
	)

	draw_set_transform(Vector2(diff_title_size.y * 1.5, (size.y + diff_title_size.x) * 0.5), -PI * 0.5)
	draw_string(font, Vector2.ZERO, "DIFFICULTY", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# X gridlines and labels
	var grid_color := Color(0.2, 0.2, 0.2, 1.0)
	var last_time_right := -INF
	var label_gap := font.get_string_size("  ", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x

	for raw_tick in x_ticks["ticks"]:
		var measure_idx := int(raw_tick)
		if measure_idx < _start_measure or measure_idx > _end_measure:
			continue

		var x := _get_x_coord(measure_idx)
		draw_line(Vector2(x, plot_top), Vector2(x, plot_bottom), grid_color)

		var time_str := format_time_mm_ss(measure_idx * seconds_per_measure)
		var time_size := font.get_string_size(time_str, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var time_left := x - time_size.x * 0.5
		if time_left > last_time_right + label_gap:
			draw_string(
				font,
				Vector2(time_left, plot_bottom + time_size.y * 1.1),
				time_str,
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				font_size
			)
			last_time_right = time_left + time_size.x

		var measure_str := str(measure_idx + 1)
		var measure_size := font.get_string_size(measure_str, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		draw_string(
			font,
			Vector2(x - measure_size.x * 0.5, plot_top - measure_size.y * 0.5),
			measure_str,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			font_size
		)

	# Y gridlines and labels
	var digits := maxi(int(y_ticks["decimals"]), 1)
	var y_padding := font.get_string_size("XX", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var ascent := font.get_ascent(font_size)

	for raw_y in y_ticks["ticks"]:
		var y := _get_y_coord(raw_y)
		draw_line(Vector2(plot_left, y), Vector2(plot_right, y), grid_color)

		var diff_str := format_float(raw_y, digits)
		var diff_size := font.get_string_size(diff_str, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		draw_string(
			font,
			Vector2(plot_left - y_padding - diff_size.x, y + ascent * 0.5),
			diff_str,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			font_size
		)

	# Plot border
	var axis_color := Color(0.5, 0.5, 0.5, 1.0)
	draw_line(Vector2(plot_left, plot_top), Vector2(plot_left, plot_bottom), axis_color)
	draw_line(Vector2(plot_right, plot_top), Vector2(plot_right, plot_bottom), axis_color)
	draw_line(Vector2(plot_left, plot_bottom), Vector2(plot_right, plot_bottom), axis_color)
	draw_line(Vector2(plot_left, plot_top), Vector2(plot_right, plot_top), axis_color)

	for i in range(_track_diffs.size()):
		var color = _track_colors[i]
		var diffs = _track_diffs[i]
		var polyline := make_polyline(diffs)
		for j in range(polyline.size()):
			if diffs[j + _start_measure] != 0.:
				draw_circle(polyline[j], 5.0, Color(color, 0.2), true, -1., true)
				draw_circle(polyline[j], 2.5, Color(color, 0.9), true, -1., true)

func set_track_colors(inst_str: String):
	var count = inst_str.length()
	_track_colors.clear()
	_track_colors.resize(count)
	for i in range(count):
		_track_colors[i] = INSTRUMENTS.get(inst_str[i], Color.WHITE)

func set_track_diffs(phrase_raw_difficulties: Array):
	var count = phrase_raw_difficulties.size()
	_track_diffs.clear()
	_track_diffs.resize(count)
	for i in range(count):
		_track_diffs[i] = PackedFloat32Array(phrase_raw_difficulties[i])


func change_timing_window(start_measure: int, end_measure: int, difficulty_ceil: int) -> void:
	if end_measure >= start_measure or end_measure <= 0:
		print("Invalid measures called in change_window")
	_start_measure = start_measure
	_end_measure = end_measure
	_difficulty_ceil = difficulty_ceil
	_recalc_ticks()

func _recalc_ticks():
	x_ticks = _compute_ticks(_start_measure, _end_measure, 10)
	y_ticks = _compute_ticks(0, _difficulty_ceil + 1)

func _get_x_coord(measure: int) -> float:
	var chart_x_max = size.x - float(_chart_margin_right)
	var ratio := (float(measure - _start_measure) / float(_end_measure - _start_measure))
	return lerpf(float(_chart_margin_left), chart_x_max, ratio)

func _get_y_coord(value: float) -> float:
	var chart_y_max = size.y - float(_chart_margin_bottom)
	var ratio := value / float(y_ticks["max"])
	return lerpf(chart_y_max, float(_chart_margin_top), ratio)

func make_polyline(phr_diffs: PackedFloat32Array) -> PackedVector2Array:
	var result = []
	for i in range(_start_measure, _end_measure):
		result.append(Vector2(_get_x_coord(i), _get_y_coord(phr_diffs[i])))
	return PackedVector2Array(result)

func _nice_num(range_val: float, round_result: bool) -> float:
	if range_val <= 0.0:
		return 1.0

	var exponent: float = floor(log(range_val) / log(10.0))
	var fraction: float = range_val / pow(10.0, exponent)
	var nice_fraction: float

	if round_result:
		if fraction < 1.5:
			nice_fraction = 1.0
		elif fraction < 3.0:
			nice_fraction = 2.0
		elif fraction < 7.0:
			nice_fraction = 5.0
		else:
			nice_fraction = 10.0
	else:
		if fraction <= 1.0:
			nice_fraction = 1.0
		elif fraction <= 2.0:
			nice_fraction = 2.0
		elif fraction <= 5.0:
			nice_fraction = 5.0
		else:
			nice_fraction = 10.0

	return nice_fraction * pow(10.0, exponent)

func _compute_ticks(min_val: float, max_val: float, max_ticks: int = 10, spacing_floor: float = -1.) -> Dictionary:
	if is_equal_approx(min_val, max_val):
		max_val = min_val + 1.0
	elif min_val > max_val:
		var tmp := min_val
		min_val = max_val
		max_val = tmp

	var tick_count: int = maxi(max_ticks, 2)
	var nice_range: float = _nice_num(max_val - min_val, false)
	var tick_spacing: float = _nice_num(nice_range / float(tick_count - 1), true)
	if spacing_floor > 0:
		tick_spacing = max(tick_spacing, spacing_floor)

	var graph_min: float = floor(min_val / tick_spacing) * tick_spacing
	var graph_max: float = ceil(max_val / tick_spacing) * tick_spacing

	# Decimal precision derived from spacing to avoid float artifacts like 0.30000000000000004.
	var exp_val: int = int(floor(log(tick_spacing) / log(10.0)))
	var decimals: int = maxi(-exp_val, 0)

	var ticks: Array[float] = []
	var current: float = graph_min
	var safety: int = 0
	while current <= graph_max + tick_spacing * 0.5 and safety < 1000:
		var clean_val: float = snappedf(current, pow(10.0, -decimals)) if decimals > 0 else round(current)
		ticks.append(clean_val)
		current += tick_spacing
		safety += 1

	return {
		"min": snappedf(graph_min, pow(10.0, -decimals)) if decimals > 0 else round(graph_min),
		"max": snappedf(graph_max, pow(10.0, -decimals)) if decimals > 0 else round(graph_max),
		"spacing": tick_spacing,
		"decimals": decimals,
		"ticks": ticks,
	}

func format_time_mm_ss(seconds: float, clamp_negative: bool = true) -> String:
	if clamp_negative and seconds < 0.0:
		seconds = 0.0

	var total_seconds := int(floor(seconds))
	@warning_ignore("integer_division")
	var minutes := total_seconds / 60
	var secs := total_seconds % 60

	return "%02d:%02d" % [minutes, secs]

func format_float(value: float, decimals: int) -> String:
	decimals = max(decimals, 0)
	var fmt := "%." + str(decimals) + "f"
	return fmt % value
