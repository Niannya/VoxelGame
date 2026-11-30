## 轨道与支撑柱的可见化：把 L03 的数据画出来。
##
## 现在没有美术资源，用程序化盒子占位：轨道 = 一格宽的薄板，柱子 = 一根竖条。
## 有正式模型后，把这里的 BoxMesh 换成 art theme 的 rail_mesh / support_mesh 即可。
class_name LevelTrackView
extends Node3D

@export var grid_path: NodePath
@export var track_path: NodePath
@export var stability_path: NodePath
@export var track_height: float = 0.08
@export var pillar_size: Vector3 = Vector3(0.7, 3.0, 0.7)

const TRACK_COLOR := Color(0.52, 0.43, 0.34)
const PILLAR_COLOR := Color(0.62, 0.46, 0.28)

var _grid: LevelVoxelGrid
var _track: LevelTrackService
var _stability: LevelStabilityService
var _cell := Vector3(2, 1, 1)
var _tracks: Dictionary = {}
var _pillars: Dictionary = {}


func _ready() -> void:
	_grid = get_node_or_null(grid_path) as LevelVoxelGrid
	_track = get_node_or_null(track_path) as LevelTrackService
	_stability = get_node_or_null(stability_path) as LevelStabilityService
	if _grid != null:
		_cell = _grid.cell_size
	if _track != null:
		_track.track_placed.connect(_add_track)
		_track.track_reclaimed.connect(_remove_track)
		for cell in _track.tracked_cells():
			_add_track(cell)
	if _stability != null:
		_stability.pillar_placed.connect(_add_pillar)


func tracked_count() -> int:
	return _tracks.size()


func pillar_count() -> int:
	return _pillars.size()


func _add_track(cell: Vector3i) -> void:
	if _tracks.has(cell):
		return
	var box := BoxMesh.new()
	box.size = Vector3(_cell.x * 0.86, track_height, _cell.z * 0.86)
	var node := MeshInstance3D.new()
	node.mesh = box
	node.material_override = _material(TRACK_COLOR)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	# 贴在地板上：格心 y 往下半个格高再抬起半个轨道厚
	node.position = _center(cell) + Vector3(0, -_cell.y * 0.5 + track_height * 0.5, 0)
	_tracks[cell] = node


func _remove_track(cell: Vector3i) -> void:
	var node: Node = _tracks.get(cell)
	if node != null:
		node.queue_free()
		_tracks.erase(cell)


func _add_pillar(cell: Vector3i) -> void:
	if _pillars.has(cell):
		return
	var box := BoxMesh.new()
	box.size = pillar_size
	var node := MeshInstance3D.new()
	node.mesh = box
	node.material_override = _material(PILLAR_COLOR)
	add_child(node)
	node.position = _center(cell) + Vector3(0, -_cell.y * 0.5 + pillar_size.y * 0.5, 0)
	_pillars[cell] = node


func _center(cell: Vector3i) -> Vector3:
	return Vector3(cell) * _cell


func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	return mat
