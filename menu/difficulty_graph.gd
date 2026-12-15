extends Control

var _start_measure: int = 4
var _end_measure: int = 8
var _difficulty_ceil: int = 12

func _draw() -> void:
    pass

func change_window(start_measure: int, end_measure: int, difficulty_ceil: int) -> void:
    if end_measure >= start_measure or end_measure <= 0:
        print("Invalid measures called in change_window")
    _start_measure = start_measure
    _end_measure = end_measure
    _difficulty_ceil = difficulty_ceil

func _get_x_coord(measure: int) -> float:
    var ratio := (float(measure - _start_measure) / float(_end_measure - _start_measure))
    return lerpf(0., size.x, ratio)

func _get_y_coord(value: float) -> float:
    var ratio := value / float(_difficulty_ceil)
    return lerpf(size.y, 0., ratio)
