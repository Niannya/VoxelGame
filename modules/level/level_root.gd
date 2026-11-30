## 关卡根节点：把 L01～L07 的部件装配起来，并对外提供一个稳定的门面。
##
## 为什么需要它：玩家侧的 mining_controller.gd 是别人的文件，它现在按老接口调用
## `raycast_block / break_block / block_broken 信号`。这里保留这些方法做**兼容层**，
## 让关卡重构不会打断队友，等他们迁到新接口再删（迁移说明见模块 AGENTS.md）。
##
## 子节点约定（不要改名，队友的 NodePath 依赖它们）：
##   Grid       LevelVoxelGrid
##   Renderer   LevelVoxelRenderer
##   LevelState LevelState
##   Track      LevelTrackService
##   Stability  LevelStabilityService
##   MineCart   LevelCartController
class_name LevelRoot
extends Node3D

## 兼容旧 mining_controller 的两参数信号（新代码请用 grid.block_broken）。
signal block_broken(pos: Vector3i, key: String)

@onready var grid: LevelVoxelGrid = get_node_or_null("Grid") as LevelVoxelGrid
@onready var renderer: LevelVoxelRenderer = get_node_or_null("Renderer") as LevelVoxelRenderer
@onready var state: LevelState = get_node_or_null("LevelState") as LevelState
@onready var track: LevelTrackService = get_node_or_null("Track") as LevelTrackService
@onready var stability: LevelStabilityService = get_node_or_null("Stability") as LevelStabilityService
@onready var cart: LevelCartController = get_node_or_null("MineCart") as LevelCartController
@onready var pouch: LevelResourcePouch = get_node_or_null("Pouch") as LevelResourcePouch


func _ready() -> void:
	if grid != null:
		grid.block_broken.connect(_on_grid_block_broken)
	# 拆轨产木 → 材料口袋自动合成柱
	if track != null and pouch != null:
		track.wood_gained.connect(pouch.add_wood)
	# 到推进门槛：矿车停下等下潜
	if state != null:
		state.descend_started.connect(_on_descend_started)


func _on_descend_started(_from: int, _to: int) -> void:
	if cart != null:
		cart.pause_for_descent()


## 新一层就绪：围绕矿车重铺矿道并补好旧轨，然后恢复行驶。
## 首测不保留旧层（换层时整层清空重建）。
func begin_next_floor() -> void:
	if grid == null or state == null:
		return
	var cart_z := float(state.route_origin_z)
	if cart != null:
		cart_z = cart.global_position.z
	var back := 8.0 if cart == null else cart.deck_half_depth + 2.0
	var z_start := cart_z + back
	grid.regenerate(z_start)
	if track != null:
		track.seed_route(int(z_start) - 12, int(z_start) + 2)
	if cart != null:
		cart.resume_after_descent()


## 车尾已经越过、可以拆的旧轨（L03 拆轨产木的入口）。
func reclaimable_cells() -> Array:
	var out: Array = []
	if track == null or cart == null:
		return out
	var tail := cart.tail_z()
	for cell in track.tracked_cells():
		if track.is_reclaimable(cell, tail):
			out.append(cell)
	return out


## 拆一格旧轨。车尾没过就不许拆，返回是否成功。
func reclaim_track(cell: Vector3i) -> bool:
	if track == null or cart == null:
		return false
	if not track.is_reclaimable(cell, cart.tail_z()):
		return false
	return track.reclaim(cell)


## 搭一根支撑柱：先扣材料，再施工。返回是否成功。
func place_pillar(cell: Vector3i) -> bool:
	if pouch == null or stability == null:
		return false
	if not pouch.take_pillar():
		return false
	return stability.add_pillar(cell)


## 本层的房间列表（L02 / L07 用）。
func rooms() -> Array:
	return [] if grid == null else grid.rooms()


func _on_grid_block_broken(cell: Vector3i, block_id: StringName, _drops: Array) -> void:
	block_broken.emit(cell, String(block_id))


# ---------------------------------------------------------------- 兼容层（给 P03/P04）
# 这些方法在"队友迁到新接口"之后就可以删，删之前请确认 mining_controller.gd 已不调用。

## 兼容：P03 瞄准。
func raycast_block(origin: Vector3, dir: Vector3, max_dist: float = 60.0) -> Dictionary:
	if grid == null:
		return {"hit": false}
	return grid.raycast_block(origin, dir, max_dist)


## 兼容：一格多大（米）。玩家侧 mining_controller 用它摆高亮和粒子。
func block_size() -> Vector3:
	if grid == null:
		return Vector3.ONE
	return grid.block_size()


## 兼容：这一格能不能挖。
func is_breakable(pos: Vector3i) -> bool:
	if grid == null:
		return false
	return grid.is_breakable(pos)


## 兼容：朝向取目标（玩家侧按交互键时调它）。
func targets_in_front(from: Vector3, facing: Vector3, reach: float) -> Array[Vector3i]:
	if grid == null:
		return []
	return grid.targets_in_front(from, facing, reach)


## 兼容：单格挖掘进度（P04 的 MiningResolver 目前调的是 voxel_world 的同名方法）。
func apply_mining_work(cell: Vector3i, work: float) -> Dictionary:
	if grid == null:
		return {"accepted": false, "progress": 0.0, "broken": false}
	return grid.apply_mining_work(cell, work)


## 兼容：读某格当前挖掘进度。
func mining_progress(cell: Vector3i) -> float:
	if grid == null:
		return 0.0
	return grid.progress_ratio(cell)


## 兼容：P04 一键破坏单格（旧写法，不带进度）。
## 新代码请用 `grid.apply_mining([cell], power, miner)`。
func break_block(pos: Vector3i) -> bool:
	if grid == null:
		return false
	grid.apply_mining([pos], {&"default": 9999.0})
	return not grid.has_block(pos)


## 兼容：L04 旧的通行判定。
func is_blocked_at(center: Vector3, half_w: float, half_d: float,
		y_min: float, y_max: float) -> bool:
	if grid == null:
		return false
	return grid.is_blocked_at(center, half_w, half_d, y_min, y_max)


## 兼容：旧矿车会调它做剖面隐藏。现在剖面由渲染层处理，这里保留空实现避免报错。
func update_cutaway(_center: Vector3, _half_depth: float) -> void:
	pass


## 兼容：旧测试读它。
func hidden_count() -> int:
	return 0
