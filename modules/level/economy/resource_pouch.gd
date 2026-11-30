## L03 材料口袋：木头 → 支撑柱的自动合成。
##
## 需求案：拆 1 格轨道产 2 根木头；同一玩家背包每凑齐 3 根木头自动合成 1 根柱。
## 这里是"背包侧"的最小实现——等 P02 背包合入后，把 `add_wood()` 换成背包入包、
## 把 `take_pillar()` 换成背包扣件即可，调用方不用改。
##
## 给其他模块的约定：
## - 产木只调 `add_wood()`；搭柱前先 `take_pillar()`，成功才允许施工。
## - 数量变化听 `pouch_changed`。
class_name LevelResourcePouch
extends Node

signal pouch_changed(wood: int, pillars: int)
## 合成了一根柱子（给 UI 播提示用）。
signal pillar_crafted(pillars: int)

## 每拆一格轨道产出的木头数。
@export var wood_per_reclaim: int = 2
## 几根木头合成一根柱。
@export var wood_per_pillar: int = 3

var wood: int = 0
var pillars: int = 0


## 拆轨入料（L03 拆轨时调）。
func add_wood(amount: int) -> void:
	if amount <= 0:
		return
	wood += amount
	_craft()
	pouch_changed.emit(wood, pillars)


## 直接给成品柱（商人购买等）。
func add_pillar(amount: int = 1) -> void:
	if amount <= 0:
		return
	pillars += amount
	pouch_changed.emit(wood, pillars)


## 取一根柱子；没有就返回 false（施工要先问这个）。
func take_pillar() -> bool:
	if pillars <= 0:
		return false
	pillars -= 1
	pouch_changed.emit(wood, pillars)
	return true


func _craft() -> void:
	while wood >= wood_per_pillar:
		wood -= wood_per_pillar
		pillars += 1
		pillar_crafted.emit(pillars)


func reset() -> void:
	wood = 0
	pillars = 0
	pouch_changed.emit(wood, pillars)
