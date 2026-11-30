## L05 丧尸实体：从矿车后方追清醒玩家，贴上就扣血。
##
## 首测不做寻路（和现有 crawler 一样直飘），走位靠出生点选在主路后方。
## 受击/死亡由玩家侧攻击调用 `take_hit()`，击杀结果通过 `died` 信号交给 L07。
##
## 数据来源：L05 §1 的五种丧尸表。
class_name LevelMonster
extends Node3D

signal contact(monster: LevelMonster, player: Node)
signal died(monster: LevelMonster, killer: Node)

## 单次接触伤害与移动速度（米/秒），来自 L05 表。
const SPECS := {
	&"zombie_wanderer": {"speed": 1.3, "damage": 1, "hp": 2, "name": "游荡丧尸"},
	&"zombie_runner": {"speed": 2.1, "damage": 1, "hp": 1, "name": "快腿丧尸"},
	&"zombie_brute": {"speed": 1.0, "damage": 2, "hp": 4, "name": "厚皮丧尸"},
	&"zombie_lunge": {"speed": 1.6, "damage": 2, "hp": 2, "name": "扑击丧尸"},
	&"zombie_foreman": {"speed": 1.8, "damage": 3, "hp": 8, "name": "工头丧尸"},
}

## 受击保护：同一只怪两次伤害之间至少隔这么久（需求案 1 秒）。
const HIT_COOLDOWN := 1.0
const HIT_RANGE := 1.2

var kind: StringName = &"zombie_wanderer"
var speed: float = 1.3
var damage: int = 1
var max_hp: int = 2
var hp: int = 2
var kills_by: Node = null

var _target: Node3D
var _cooldown := 0.0


func configure(p_kind: StringName, depth: int = 1) -> void:
	kind = p_kind
	var spec: Dictionary = SPECS.get(kind, SPECS[&"zombie_wanderer"])
	speed = float(spec["speed"])
	damage = int(spec["damage"])
	max_hp = int(spec["hp"]) + maxi(0, depth - 1) / 3
	hp = max_hp


func take_hit(amount: int = 1, killer: Node = null) -> void:
	hp -= amount
	if hp <= 0:
		kills_by = killer
		died.emit(self, killer)
		queue_free()


func _process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	if _target == null or not is_instance_valid(_target):
		_target = _nearest_player()
	if _target == null:
		return

	var to: Vector3 = _target.global_position - global_position
	to.y = 0.0
	if to.length() <= HIT_RANGE:
		if _cooldown <= 0.0 and _target.has_method("take_hit"):
			_target.take_hit(damage)
			_cooldown = HIT_COOLDOWN
			contact.emit(self, _target)
		return

	global_position += to.normalized() * speed * delta


func _nearest_player() -> Node3D:
	var best: Node3D = null
	var best_d := 1e9
	for p in get_tree().get_nodes_in_group("player"):
		if p.is_down:
			continue
		var d: float = (p as Node3D).global_position.distance_to(global_position)
		if d < best_d:
			best_d = d
			best = p
	return best
