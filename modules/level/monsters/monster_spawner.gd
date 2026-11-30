## L05 丧尸刷怪：抽怪表 + 运行时（生成、层尾工头保底、尸潮窗口）。
##
## 抽怪规则见 L05 §2/§3：两路独立判定、工头不冲抵保底、每个保底名额只触发一次。
## 实体是 `LevelMonster`（直飘追人、接触扣血、1 秒受击保护）。
## 尸潮（事件 18）由 L07 调 `start_horde()` 开启，窗口内暂停常规补怪、在场上限 +2。
##
## 给其他模块的约定：P08 只接收 `contact` 事件；击杀结果听 `monster_died` 再交给 L07。
class_name LevelMonsterSpawner
extends Node

signal spawned(kind: StringName)
signal monster_died(kind: StringName, killer: Node)
signal wave_started(count: int)
signal horde_started(seconds: float)
signal horde_ended()

## 常规补怪间隔（秒）。
@export var spawn_interval: float = 8.0
## 刷在矿车后方多远（米）。
@export var spawn_behind: float = 15.0
## 常规在场上限。
@export var alive_cap: int = 6
## 尸潮窗口长度（秒）。
@export var horde_window: float = 15.0
## 尸潮窗口内的补怪间隔（秒）。
@export var horde_interval: float = 2.0
## 尸潮期间在场上限的增量（需求案 +2）。
@export var horde_cap_bonus: int = 2
## 自定义丧尸场景；留空则用代码生成的 LevelMonster。
@export var monster_scene: PackedScene

@export var state_path: NodePath
@export var cart_path: NodePath

var _state: LevelState
var _cart: Node3D
var _rng := RandomNumberGenerator.new()
var _timer := 0.0
var _horde_left := 0.0
var _quota_spawned: Dictionary = {}   # depth -> 已刷工头数
var _alive: Array = []

## 四种普通怪的 id（与美术/预制体命名一致）。
const WANDERER := &"zombie_wanderer"
const RUNNER := &"zombie_runner"
const BRUTE := &"zombie_brute"
const LUNGE := &"zombie_lunge"
const FOREMAN := &"zombie_foreman"

## 常规刷怪概率表（需求案 L05 §2）。同一档内每层数值相同。
## "none" 表示这一轮不出普通怪。
const NORMAL_BANDS := [
	{
		"max_depth": 1,
		"weights": {&"zombie_wanderer": 70, &"zombie_runner": 14, &"zombie_brute": 10,
			&"zombie_lunge": 5, &"none": 1},
		"foreman": 5,
	},
	{
		"max_depth": 2,
		"weights": {&"zombie_wanderer": 60, &"zombie_runner": 16, &"zombie_brute": 15,
			&"zombie_lunge": 7, &"none": 2},
		"foreman": 6,
	},
	{
		"max_depth": 4,
		"weights": {&"zombie_wanderer": 48, &"zombie_runner": 17, &"zombie_brute": 20,
			&"zombie_lunge": 11, &"none": 4},
		"foreman": 8,
	},
	{
		"max_depth": 6,
		"weights": {&"zombie_wanderer": 38, &"zombie_runner": 18, &"zombie_brute": 23,
			&"zombie_lunge": 15, &"none": 6},
		"foreman": 10,
	},
	{
		"max_depth": 999,
		"weights": {&"zombie_wanderer": 31, &"zombie_runner": 18, &"zombie_brute": 25,
			&"zombie_lunge": 18, &"none": 8},
		"foreman": 12,
	},
]


static func band_for(depth: int) -> Dictionary:
	for band in NORMAL_BANDS:
		if depth <= int(band["max_depth"]):
			return band
	return NORMAL_BANDS[NORMAL_BANDS.size() - 1]


## 普通怪路线：返回怪 id，或 &"none" 表示本轮不出。
static func pick_normal(depth: int, rng: RandomNumberGenerator) -> StringName:
	var weights: Dictionary = band_for(depth)["weights"]
	var total := 0
	for key in weights:
		total += int(weights[key])
	var pick := rng.randi_range(0, total - 1)
	var cursor := 0
	for key in weights:
		cursor += int(weights[key])
		if pick < cursor:
			return key
	return &"none"


## 工头路线：与普通怪独立判定，同轮可能两路都出。
static func roll_foreman(depth: int, rng: RandomNumberGenerator) -> bool:
	var chance: int = int(band_for(depth)["foreman"])
	return rng.randi_range(0, 99) < chance


## 层尾保底数量：2 × 层数。
static func foreman_quota(depth: int) -> int:
	return 2 * depth


## 保底起点（本层已走格数）：本层长度 − 10。
static func foreman_start_floor_progress(depth: int) -> int:
	return maxi(0, 50 * depth - 10)


# ---------------------------------------------------------------- 运行时

func _ready() -> void:
	_rng.randomize()
	_state = get_node_or_null(state_path) as LevelState
	_cart = get_node_or_null(cart_path) as Node3D
	_timer = spawn_interval * 0.5


func alive_count() -> int:
	return _alive.size()


func start_horde(seconds: float = -1.0) -> void:
	_horde_left = horde_window if seconds <= 0.0 else seconds
	_timer = minf(_timer, horde_interval)
	horde_started.emit(_horde_left)


func is_horde_active() -> bool:
	return _horde_left > 0.0


func _process(delta: float) -> void:
	_cleanup()
	if _state == null or _cart == null:
		return

	if _horde_left > 0.0:
		_horde_left -= delta
		if _horde_left <= 0.0:
			_horde_left = 0.0
			horde_ended.emit()

	_timer -= delta
	if _timer > 0.0:
		return
	_timer = horde_interval if is_horde_active() else spawn_interval

	if is_horde_active():
		# 尸潮期间暂停常规补怪，只出尸潮群
		_spawn_group(2)
		return
	_spawn_normal()
	_try_foreman()


func _spawn_normal() -> void:
	if alive_count() >= alive_cap:
		return
	var kind := pick_normal(_state.depth, _rng)
	if kind == &"none":
		return
	_spawn(kind)


## 层尾工头保底：本层推进到最后 10 格起，按 2×d 的名额逐只放，每个名额只放一次。
func _try_foreman() -> void:
	var depth := _state.depth
	var quota := foreman_quota(depth)
	var spawned_so_far := int(_quota_spawned.get(depth, 0))
	if spawned_so_far >= quota:
		return
	if _state.floor_progress() < foreman_start_floor_progress(depth):
		return
	# 名额用完后，工头可以超过在场上限（需求案：保底不占常规名额）
	if _spawn(FOREMAN) != null:
		_quota_spawned[depth] = spawned_so_far + 1


func _spawn_group(count: int) -> void:
	var cap := alive_cap + horde_cap_bonus
	for _i in count:
		if alive_count() >= cap:
			return
		var kind := pick_normal(_state.depth, _rng)
		if kind == &"none":
			kind = WANDERER
		_spawn(kind)


func _spawn(kind: StringName) -> LevelMonster:
	if _cart == null:
		return null
	var monster: LevelMonster
	if monster_scene != null:
		monster = monster_scene.instantiate() as LevelMonster
	if monster == null:
		monster = LevelMonster.new()
	monster.configure(kind, _state.depth)
	monster.add_to_group("crawler")
	monster.died.connect(func(_m: LevelMonster, killer: Node) -> void: monster_died.emit(kind, killer))
	add_child(monster)
	monster.global_position = Vector3(
		_rng.randf_range(-2.0, 2.0),
		_cart.global_position.y + 1.0,
		_cart.global_position.z + spawn_behind)
	_alive.append(monster)
	spawned.emit(kind)
	return monster


func _cleanup() -> void:
	var kept: Array = []
	for m in _alive:
		if is_instance_valid(m):
			kept.append(m)
	_alive = kept
