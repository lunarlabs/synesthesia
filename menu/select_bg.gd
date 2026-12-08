extends Node3D

@onready var tet = $Tetrahedron
@onready var cyl = $Cylinder

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	cyl.rotate_y(delta * 0.25)
	tet.rotation += Vector3(0.3 * delta, -0.2 * delta, 0)
