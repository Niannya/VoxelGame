## 矿道生成器（L02 的地形侧）：决定"这一层矿洞长什么样"。
##
## 做成 Resource 是为了将来能存成 .tres 给不同层/不同关卡复用，
## 也让"生成规则"和"格子存储"（LevelVoxelGrid）分开——想换生成算法不用动网格代码。
##
## 一层的结构：
##   起始空腔（矿车停靠）→ 主矿道（长度 = 50 × 层数 格）→ 层尾
## 主矿道上预留随机房间（默认 9 格宽 × 12 格深），房内只掉一种矿；
## 房间在生成时就存在，玩家挖开入口后才会走到，`grid.room_revealed` 在那时发出。
@tool
class_name LevelMineGenerator
extends Resource

## 内部半宽（格）。1 => 矿道净宽 3 格 = 6 米。
@export var interior_half_width: int = 1
## 填矿高度（格）。3 => 一面矿 3×3。
@export var interior_height: int = 3
## 起始空腔尾端的 z。
@export var z_start: int = 6
## 起始空腔长度（格）。
@export var chamber_length: int = 16
## +X 侧最后生成到哪一列（相机在 +X 侧，不砌墙）。
@export var near_edge_cell: int = 1
## 远侧外壳砌到的高度（纯背景板，要盖过镜头）。
@export var backdrop_top: int = 18
@export var rng_seed: int = 20261120

## 每层预留几个随机房间。
@export var rooms_per_floor: int = 2
## 每层撒几个幸运方块。
@export var lucky_blocks_per_floor: int = 2
## 房间半宽（格）：4 => 9 格宽 = 18 米。
@export var room_half_width: int = 4
## 房间深度（格，沿 z）。
@export var room_length: int = 12
## 房型候选（与 LevelLootDataL01.build_mineral_room 的键一致）。
@export var room_types: Array[StringName] = [&"moonstone", &"gold", &"diamond", &"uranium"]

## 普通岩石的候选 id（随机挑一个，纯表现差异）。
@export var stone_ids: Array[StringName] = [&"stone_a", &"stone_b"]
## 边界的不可破坏方块 id。
@export var boundary_id: StringName = &"bedrock"

var _rng := RandomNumberGenerator.new()
var _rooms: Array = []   # [{id, type, x_min, x_max, z_min, z_max}]


func build(grid: LevelVoxelGrid, state: LevelState) -> void:
	_rng.seed = rng_seed
	_rooms.clear()

	var depth: int = 1 if state == null else state.depth
	var length: int = 50 * depth if state == null else state.floor_length(depth)
	var hw := interior_half_width
	var h := interior_height
	var z_lo := z_start - length + 1
	var chamber_end := z_start - chamber_length + 1

	_plan_rooms(depth, hw, z_lo, chamber_end)

	# 地面 / 远侧外壳 / 起始空腔尾墙：按"这一段是不是房间"决定横向范围
	for k in range(z_lo, z_start + 1):
		var ext := _extent_at(k, hw)
		for i in range(int(ext.x) - 1, int(ext.y) + 2):
			_put(grid, state, Vector3i(i, -1, k))
			_put(grid, state, Vector3i(i, -2, k))
		for j in range(-2, backdrop_top):
			_put_boundary(grid, state, Vector3i(int(ext.x) - 1, j, k))

	# 空腔之后整段堵死，玩家必须自己挖开
	for k in range(z_lo, chamber_end):
		var ext := _extent_at(k, hw)
		for i in range(int(ext.x), int(ext.y) + 1):
			for j in range(0, h):
				_put(grid, state, Vector3i(i, j, k))

	# 房间登记：房内所有可采矿格只掉一种矿，入口挖开后才算"显现"
	for room in _rooms:
		# 入口封死：房间朝 +Z 的那一面也铺满，否则从侧面直接看穿，"显现"就没有意义
		for i in range(int(room["x_min"]), int(room["x_max"]) + 1):
			for j in range(0, h):
				var seal := Vector3i(i, j, int(room["z_max"]) + 1)
				if not grid.has_block(seal):
					_put(grid, state, seal)

		grid.add_room(room, LevelLootDataL01.build_mineral_room(StringName(room["type"])))
		# 房间格打上 room_id，掉落按房间表结算
		for k in range(int(room["z_min"]), int(room["z_max"]) + 1):
			for i in range(int(room["x_min"]), int(room["x_max"]) + 1):
				for j in range(0, h):
					var pos := Vector3i(i, j, k)
					if grid.has_block(pos):
						grid.assign_room(pos, StringName(room["id"]))

	# 空腔尾墙，避免回望看到虚空（高度和远侧墙一致，否则交界处会矮一层）
	for i in range(-hw - 1, hw + 2):
		for j in range(-2, backdrop_top):
			_put(grid, state, Vector3i(i, j, z_start + 1))

	_scatter_lucky(grid, state, hw, h, z_lo, chamber_end)


## 撒幸运方块：从已填的矿里随机挑几格换成 lucky（挖开触发 L07 的 11~14）。
func _scatter_lucky(grid: LevelVoxelGrid, state: LevelState, hw: int, h: int,
		z_lo: int, chamber_end: int) -> void:
	var left := lucky_blocks_per_floor
	var guard := 0
	while left > 0 and guard < 400:
		guard += 1
		var k := _rng.randi_range(z_lo, chamber_end - 1)
		var i := _rng.randi_range(-hw, near_edge_cell)
		var j := _rng.randi_range(0, h - 1)
		var pos := Vector3i(i, j, k)
		var id := grid.block_id_at(pos)
		if id == &"stone_a" or id == &"stone_b":
			grid.set_cell(pos, &"lucky", _depth_for(state, k))
			left -= 1


## 规划本层房间：沿主矿道等距放几个，避开起始空腔和层尾。
func _plan_rooms(depth: int, hw: int, z_lo: int, chamber_end: int) -> void:
	if rooms_per_floor <= 0:
		return
	var newest := z_lo + room_length        # 房间最深处（z 更小 = 更远）
	var oldest := chamber_end - 2           # 房间最浅处（不能让入口落在空腔里）
	if newest >= oldest:
		return
	for i in range(rooms_per_floor):
		var t := (float(i) + 1.0) / (float(rooms_per_floor) + 1.0)
		var z_center := int(round(lerpf(float(oldest), float(newest), t)))
		var type: StringName = room_types[_rng.randi_range(0, room_types.size() - 1)]
		_rooms.append({
			"id": "room_%d_%d" % [depth, i],
			"type": String(type),
			"x_min": -room_half_width,
			"x_max": room_half_width,
			"z_min": z_center - room_length + 1,
			"z_max": z_center,
		})


## 这一段 z 的横向范围：房间段更宽，普通矿道段窄。
func _extent_at(k: int, hw: int) -> Vector2i:
	for room in _rooms:
		if k >= int(room["z_min"]) and k <= int(room["z_max"]):
			return Vector2i(int(room["x_min"]), int(room["x_max"]))
	return Vector2i(-hw, near_edge_cell)


func _depth_for(state: LevelState, z: int) -> int:
	return 1 if state == null else state.depth_at_z(float(z))


func _put(grid: LevelVoxelGrid, state: LevelState, pos: Vector3i) -> void:
	var id: StringName = &"stone_a"
	if not stone_ids.is_empty():
		id = stone_ids[_rng.randi_range(0, stone_ids.size() - 1)]
	grid.set_cell(pos, id, _depth_for(state, pos.z))


func _put_boundary(grid: LevelVoxelGrid, state: LevelState, pos: Vector3i) -> void:
	grid.set_cell(pos, boundary_id, _depth_for(state, pos.z))
