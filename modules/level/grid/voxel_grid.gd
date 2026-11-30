## L01 矿洞格子：唯一的方块数据与挖掘结算入口。
##
## 这个类**不碰任何渲染**。谁想画方块，订阅 `cell_changed` 自己画（见 LevelVoxelRenderer）。
## 这样"挖了什么"和"长什么样"可以分开改、分开测。
##
## 尺度：一格 = 一个矿块，尺寸由 `cell_size` 决定（首测 2×1×1 米，与现有玩法一致）。
## 对外坐标一律是世界坐标（米），内部用格子下标；换算只在这一个文件里做。
##
## 给其他模块的调用面（别用别的）：
##   apply_mining(cells, power, miner) -> Array[Dictionary]    # P04 挖掘提交
##   targets_in_front(from, facing, reach) -> Array[Vector3i]  # P03 前方一"片"可挖格
##   is_breakable(cell) -> bool                                # 能不能挖
##   block_size() -> Vector3                                   # 一格多大（米）
##   raycast_block(origin, dir, max_dist) -> Dictionary        # 射线拾取
##   is_blocked_at(center, half_w, half_d, y_min, y_max)       # L04 通行判定
##   has_block / block_id_at / cell_depth / progress_ratio     # 只读查询
##   signals: cell_changed / block_damaged / block_broken / cell_cleared
##
## 不变量：
## - 每格最多保存 1 件基础掉落，只在进度到阈值的那一次结算。
## - is_boundary 的方块永远不会被破坏，也不会产生掉落。
## - 格子被破坏后立即从 _cells 移除，`cell_cleared` 与 `block_broken` 同时发出。
class_name LevelVoxelGrid
extends Node

## 单元格状态有任何变化（新增 / 破坏）都会发。
signal cell_changed(cell: Vector3i)
## 挖了但没挖穿。ratio 是 0～1 的进度比例，表现层用它换裂纹档位。
signal block_damaged(cell: Vector3i, ratio: float)
## 挖穿了。drops 是本次结算出的基础掉落（0 或 1 件）。
signal block_broken(cell: Vector3i, block_id: StringName, drops: Array)
## 通路清开（L03 铺轨、L04 通行都听这个）。
signal cell_cleared(cell: Vector3i)
## 房间入口被完全挖开，房间"显现"（L02 / L07 听这个）。
signal room_revealed(room: Dictionary)


## 一格的运行期状态。位置是字典的键，所以这里不存坐标。
class Cell:
	var id: StringName
	var progress: float
	var depth: int
	## 所属房间 id（不在房间里就是空）。
	var room_id: StringName = &""
	## 掉落表覆盖：房间格用自己的表（只掉一种矿），普通格用全局表。
	var loot: LevelLootTable = null

	func _init(p_id: StringName, p_depth: int) -> void:
		id = p_id
		depth = p_depth


## 一格的世界尺寸（米）。首测 2×1×1：一面矿 3×3 格 = 6 宽 × 3 高。
@export var cell_size: Vector3 = Vector3(2.0, 1.0, 1.0)
@export var block_types: Array[LevelBlockType] = []
@export var loot_table: LevelLootTable
@export var rng_seed: int = 20261120
## 生成器负责"矿道长什么样"，网格只负责存。留空则不生成。
@export var generator: LevelMineGenerator
## 深度来源（L02）。留空则所有格子按第 1 层结算。
@export var level_state: LevelState
@export var auto_generate: bool = true
## targets_in_front 向上探测多少格（一面矿的高度）。
@export var probe_height: int = 3

var _cells: Dictionary = {}
var _by_id: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _generated := false
var _rooms: Array = []            # [{id, type, x_min, x_max, z_min, z_max, loot, entrance, revealed}]
var _room_index: Dictionary = {}  # room_id -> 上面那个字典


func _ready() -> void:
	_rng.seed = rng_seed
	if cell_size.x <= 0.0 or cell_size.y <= 0.0 or cell_size.z <= 0.0:
		push_warning("cell_size 不能为零，回退到 2×1×1")
		cell_size = Vector3(2.0, 1.0, 1.0)
	if level_state == null:
		level_state = get_node_or_null("../LevelState") as LevelState
	# 场景没手工填数据时用首测默认值，保证"拖进场景就能跑"
	if block_types.is_empty():
		block_types = LevelDefaults.block_types()
	if loot_table == null:
		loot_table = LevelDefaults.loot_table()
	if generator == null:
		generator = LevelDefaults.generator()
	_rebuild_id_index()
	if auto_generate and generator != null and not _generated:
		generate()


## 一格多大（米）。玩家侧的 mining_controller 依赖这个方法名。
func block_size() -> Vector3:
	return cell_size


## 格心的世界坐标。
func cell_center(cell: Vector3i) -> Vector3:
	return Vector3(cell) * cell_size


## 方块类型表重建（改了 block_types 之后调用）。
func _rebuild_id_index() -> void:
	_by_id.clear()
	for bt in block_types:
		if bt == null:
			continue
		if _by_id.has(bt.id):
			push_warning("重复的方块 id: %s" % bt.id)
		_by_id[bt.id] = bt


func get_block_type(id: StringName) -> LevelBlockType:
	return _by_id.get(id)


func generate() -> void:
	if _generated or generator == null:
		return
	_generated = true
	generator.build(self, level_state)


## 换层：清空当前层并就地重生成。`origin_z` 是新一层起始空腔的尾端 z。
## 旧层不做保留（首测），所以调用前请确保已经结算完旧层的东西。
func regenerate(origin_z: float) -> void:
	_cells.clear()
	_rooms.clear()
	_room_index.clear()
	_generated = false
	if generator == null:
		return
	generator.z_start = int(round(origin_z))
	generate()
	for pos in _cells:
		cell_changed.emit(pos)


# ---------------------------------------------------------------- 写入

## 生成器 / 测试专用：直接放一格。会发 cell_changed。
func set_cell(cell: Vector3i, block_id: StringName, depth: int = 1) -> void:
	if not _by_id.has(block_id):
		push_warning("未知方块 id: %s" % block_id)
	_cells[cell] = Cell.new(block_id, depth)
	cell_changed.emit(cell)


## 生成器 / 测试专用：清掉一格，不结算掉落。
func clear_cell(cell: Vector3i) -> void:
	if _cells.erase(cell):
		cell_changed.emit(cell)
		cell_cleared.emit(cell)
		_check_rooms()


# ---------------------------------------------------------------- 房间（L02）

## 登记一个房间：入口格全部清空时发 `room_revealed`。
## room 需要 {id, type, x_min, x_max, z_min, z_max}。
func add_room(room: Dictionary, loot: LevelLootTable) -> void:
	var info := room.duplicate()
	info["loot"] = loot
	info["revealed"] = false
	info["entrance"] = _entrance_cells(info)
	_rooms.append(info)
	_room_index[StringName(info["id"])] = info


## 把某一格划进房间（掉落走房间表）。
func assign_room(cell: Vector3i, room_id: StringName) -> void:
	var cell_state: Cell = _cells.get(cell)
	var info: Dictionary = _room_index.get(room_id, {})
	if cell_state == null or info.is_empty():
		return
	cell_state.room_id = room_id
	cell_state.loot = info["loot"]


func rooms() -> Array:
	return _rooms.duplicate()


func room_id_at(cell: Vector3i) -> StringName:
	var cell_state: Cell = _cells.get(cell)
	return &"" if cell_state == null else cell_state.room_id


## 入口：房间朝 +Z 的那一面（玩家从浅处挖过来）。
func _entrance_cells(info: Dictionary) -> Array:
	var out: Array = []
	for i in range(int(info["x_min"]), int(info["x_max"]) + 1):
		for j in range(0, probe_height):
			out.append(Vector3i(i, j, int(info["z_max"]) + 1))
	return out


func _check_rooms() -> void:
	for info in _rooms:
		if bool(info["revealed"]):
			continue
		var blocked := false
		for c in info["entrance"]:
			if _cells.has(c):
				blocked = true
				break
		if not blocked:
			info["revealed"] = true
			room_revealed.emit(info)


## P04 挖掘提交。
## power 是破岩词条，例如 {"stone": 1.0, "ore": 0.5}；
## 取不到对应类别时回退到 "default"（默认 1.0）。
## 返回逐格结果：[{cell, destroyed, ratio, drops}]，表现层据此播动画。
func apply_mining(cells: Array, power: Dictionary, miner: Node = null) -> Array:
	var results: Array = []
	for c in cells:
		var pos: Vector3i = c
		var cell: Cell = _cells.get(pos)
		if cell == null:
			continue
		var bt: LevelBlockType = _by_id.get(cell.id)
		if bt == null or bt.is_boundary:
			continue

		var amount := _power_for(bt, power)
		if amount <= 0.0:
			continue

		cell.progress += amount
		var need: float = maxf(bt.hardness, 0.001)
		if cell.progress >= need:
			var drops := _destroy(pos, cell)
			results.append({"cell": pos, "destroyed": true, "ratio": 1.0, "drops": drops})
		else:
			var ratio: float = clampf(cell.progress / need, 0.0, 1.0)
			block_damaged.emit(pos, ratio)
			results.append({"cell": pos, "destroyed": false, "ratio": ratio, "drops": []})
	return results


## 单格入口，兼容 P04 现有调用（work = 这次挥击作用在这一格上的破岩量）。
## 返回 {accepted, progress, broken}，形状与 voxel_world.apply_mining_work 一致，
## 这样 `MiningResolver` 不用改就能接到本模块。
func apply_mining_work(cell: Vector3i, work: float) -> Dictionary:
	var results := apply_mining([cell], {&"default": work}, null)
	if results.is_empty():
		return {"accepted": false, "progress": progress_ratio(cell), "broken": false}
	return {"accepted": true, "progress": results[0]["ratio"], "broken": results[0]["destroyed"]}


func _power_for(bt: LevelBlockType, power: Dictionary) -> float:
	if power.has(bt.category):
		return float(power[bt.category])
	if power.has(&"default"):
		return float(power[&"default"])
	return 1.0


func _destroy(pos: Vector3i, cell: Cell) -> Array:
	var drops: Array = []
	var table: LevelLootTable = cell.loot if cell.loot != null else loot_table
	if table != null:
		var entry: LevelLootEntry = table.roll(cell.depth, _rng)
		if entry != null:
			drops.append({
				"item_id": entry.item_id,
				"display_name": entry.display_name,
				"price": entry.price,
				"tier": entry.tier,
				"is_natural_mineral": entry.is_natural_mineral,
			})

	var block_id := cell.id
	_cells.erase(pos)
	cell_changed.emit(pos)
	cell_cleared.emit(pos)
	_check_rooms()
	block_broken.emit(pos, block_id, drops)
	return drops


# ---------------------------------------------------------------- 只读查询

func has_block(cell: Vector3i) -> bool:
	return _cells.has(cell)


func block_id_at(cell: Vector3i) -> StringName:
	var cell_state: Cell = _cells.get(cell)
	return &"" if cell_state == null else cell_state.id


func cell_depth(cell: Vector3i) -> int:
	var cell_state: Cell = _cells.get(cell)
	return 1 if cell_state == null else cell_state.depth


## 0～1；格子不存在时返回 0。
func progress_ratio(cell: Vector3i) -> float:
	var cell_state: Cell = _cells.get(cell)
	if cell_state == null:
		return 0.0
	var bt: LevelBlockType = _by_id.get(cell_state.id)
	if bt == null:
		return 0.0
	return clampf(cell_state.progress / maxf(bt.hardness, 0.001), 0.0, 1.0)


## 这一格能不能被挖：存在、非边界、且在底板层以上。
func is_breakable(cell: Vector3i) -> bool:
	if cell.y < 0:
		return false
	var cell_state: Cell = _cells.get(cell)
	if cell_state == null:
		return false
	var bt: LevelBlockType = _by_id.get(cell_state.id)
	return bt != null and not bt.is_boundary


func cell_count() -> int:
	return _cells.size()


## 所有格子的坐标（渲染层和存档用；不要拿来改数据）。
func cell_positions() -> Array:
	return _cells.keys()


## 按方块 id 分组的坐标（渲染层一次性铺 MultiMesh 用）。
func cells_by_id() -> Dictionary:
	var out: Dictionary = {}
	for pos in _cells:
		var cell_state: Cell = _cells[pos]
		if not out.has(cell_state.id):
			out[cell_state.id] = []
		out[cell_state.id].append(pos)
	return out


## 包围盒是否被方块占据（L04 通行判定）。参数是世界坐标/米。
func is_blocked_at(center: Vector3, half_w: float, half_d: float,
		y_min: float, y_max: float) -> bool:
	for i in _span(0, center.x - half_w, center.x + half_w):
		for j in _span(1, y_min, y_max):
			for k in _span(2, center.z - half_d, center.z + half_d):
				if _cells.has(Vector3i(i, j, k)):
					return true
	return false


## 盒内所有实心格（L04 用来标"是哪几块挡住车"）。
func solid_cells_in(center: Vector3, half_w: float, half_d: float,
		y_min: float, y_max: float) -> Array:
	var out: Array = []
	for i in _span(0, center.x - half_w, center.x + half_w):
		for j in _span(1, y_min, y_max):
			for k in _span(2, center.z - half_d, center.z + half_d):
				var pos := Vector3i(i, j, k)
				if _cells.has(pos):
					out.append(pos)
	return out


# ---------------------------------------------------------------- 朝向取目标（P03）

## 从玩家位置沿朝向推进，取最近的一"片"可挖方块（同一列上所有高度）。
## reach 是世界距离（米），与玩家侧 mining_controller 的 reach_distance 同口径。
func targets_in_front(from: Vector3, facing: Vector3, reach: float) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	if facing.length_squared() < 0.0001:
		return out

	var d := facing.normalized()
	var along_x := absf(d.x) >= absf(d.z)
	var axis := 0 if along_x else 2
	var other_axis := 2 if along_x else 0
	var dir := 1 if (d.x if along_x else d.z) > 0.0 else -1

	var start := _index_of(axis, from[axis])
	var fixed := _index_of(other_axis, from[other_axis])
	var half: float = cell_size[axis] * 0.5

	for step in range(1, 11):
		var c := start + dir * step
		var slice: Array[Vector3i] = []
		for j in range(0, probe_height):
			var p := Vector3i(c, j, fixed) if along_x else Vector3i(fixed, j, c)
			if is_breakable(p):
				slice.append(p)
		if slice.is_empty():
			continue

		# 玩家到这一片近面的距离
		var gap: float = absf(from[axis] - float(c) * cell_size[axis]) - half
		if gap > reach:
			return []
		return slice

	return out


# ---------------------------------------------------------------- 坐标换算

## 世界坐标 → 格下标（格心在 size 的整数倍上）。
func _index_of(axis: int, world: float) -> int:
	var s: float = cell_size[axis]
	return floori(world / s + 0.5)


## 世界区间 [a, b] 覆盖到的格下标。
func _span(axis: int, a: float, b: float) -> Array[int]:
	var s: float = cell_size[axis]
	var lo := floori(a / s + 0.5)
	var hi := floori(b / s - 0.0001 + 0.5)
	var out: Array[int] = []
	for v in range(lo, hi + 1):
		out.append(v)
	return out


# ---------------------------------------------------------------- 拾取

## 体素 DDA。不依赖碰撞体，能精确选中方块本身。
## 各轴格宽不同：先把世界坐标归一化到"格宽为 1"的空间再做标准 DDA，
## 这样 t 参数仍等于世界距离，max_dist 不受影响。
func raycast_block(origin: Vector3, dir: Vector3, max_dist: float = 60.0) -> Dictionary:
	if dir.length_squared() < 0.000001:
		return {"hit": false}

	var d := dir.normalized()
	var o := Vector3(
		origin.x / cell_size.x + 0.5,
		origin.y / cell_size.y + 0.5,
		origin.z / cell_size.z + 0.5)
	var dq := Vector3(d.x / cell_size.x, d.y / cell_size.y, d.z / cell_size.z)

	var cell := Vector3i(floori(o.x), floori(o.y), floori(o.z))
	var step := Vector3i(_axis_step(dq.x), _axis_step(dq.y), _axis_step(dq.z))
	var t_delta := Vector3(_inv_or_inf(dq.x), _inv_or_inf(dq.y), _inv_or_inf(dq.z))
	var t_max := Vector3(
		_first_t(o.x, cell.x, dq.x), _first_t(o.y, cell.y, dq.y), _first_t(o.z, cell.z, dq.z))

	var normal := Vector3i.ZERO
	for _i in 256:
		if _cells.has(cell):
			return {"hit": true, "pos": cell, "normal": normal}

		if t_max.x < t_max.y and t_max.x < t_max.z:
			if t_max.x > max_dist:
				break
			cell.x += step.x
			t_max.x += t_delta.x
			normal = Vector3i(-step.x, 0, 0)
		elif t_max.y < t_max.z:
			if t_max.y > max_dist:
				break
			cell.y += step.y
			t_max.y += t_delta.y
			normal = Vector3i(0, -step.y, 0)
		else:
			if t_max.z > max_dist:
				break
			cell.z += step.z
			t_max.z += t_delta.z
			normal = Vector3i(0, 0, -step.z)

	return {"hit": false}


func _axis_step(v: float) -> int:
	if v > 0.0:
		return 1
	if v < 0.0:
		return -1
	return 0


func _inv_or_inf(v: float) -> float:
	if is_zero_approx(v):
		return INF
	return absf(1.0 / v)


func _first_t(o: float, cell: int, d: float) -> float:
	if d > 0.0:
		return (float(cell) + 1.0 - o) / d
	if d < 0.0:
		return (o - float(cell)) / -d
	return INF
