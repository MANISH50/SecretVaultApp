class_name FlatGround
extends RefCounted
## Simple ground for tests: a flat plane (optionally tilted) and an optional water area.

var h := 0.0
var slope := Vector2.ZERO      # dh/dx, dh/dz
var water_level := -INF
var water_x_min := INF         # water where x > water_x_min


func height_at(x: float, z: float) -> float:
	return h + slope.x * x + slope.y * z


func normal_at(_x: float, _z: float) -> Vector3:
	return Vector3(-slope.x, 1.0, -slope.y).normalized()


func water_at(x: float, _z: float) -> float:
	return water_level if x > water_x_min else -INF
