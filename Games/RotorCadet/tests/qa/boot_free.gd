extends SceneTree
## Boot for the free-flight play-through: $G --headless --path . -s res://tests/qa/boot_free.gd
## (options in free_play.gd). A Node script does the work so it can use the autoloads.

func _initialize() -> void:
	var n: Node = load("res://tests/qa/free_play.gd").new()
	root.add_child.call_deferred(n)
