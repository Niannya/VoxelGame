## L06 商人的两类"服务"：借枕木、货物押运。
##
## 借料：队伍没有可用支撑柱、且有矿段进入预警时，可借 2 根木料；
##       下次遇到同一商人归还，归还后给额外补给（这里发 1 根成品柱）。
## 押运：接单时记下货物价值；途中卖掉的部分从待交量里扣；交付按剩余价值 ×2 结算。
##
## 只做规则与状态，界面和金币由 U04 / EconomyService 负责。
class_name LevelMerchantService
extends Node

signal loan_taken(wood: int, debt: int)
signal loan_repaid()
signal escort_accepted(value: int)
signal escort_progress(remaining: int)
signal escort_delivered(payout: int)

## 一次借多少根木头。
@export var loan_wood: int = 2
## 归还后额外补给几根成品柱。
@export var repay_bonus_pillars: int = 1

var debt_wood: int = 0
var _escort_active := false
var _escort_remaining := 0


# ---------------------------------------------------------------- 借料

## 能不能借：缺柱子 + 又有矿段预警，且当前没有未还的债。
func can_borrow(has_pillar: bool, warning_segment: bool) -> bool:
	return not has_pillar and warning_segment and debt_wood == 0


func borrow(pouch: LevelResourcePouch) -> bool:
	if pouch == null or debt_wood > 0:
		return false
	debt_wood = loan_wood
	pouch.add_wood(loan_wood)
	loan_taken.emit(loan_wood, debt_wood)
	return true


## 归还（可分次）。还清时给额外补给并返回 true。
func repay(amount: int, pouch: LevelResourcePouch = null) -> bool:
	if debt_wood <= 0 or amount <= 0:
		return false
	debt_wood = maxi(0, debt_wood - amount)
	if debt_wood == 0:
		if pouch != null and repay_bonus_pillars > 0:
			pouch.add_pillar(repay_bonus_pillars)
		loan_repaid.emit()
		return true
	return false


# ---------------------------------------------------------------- 押运

func accept_escort(value: int) -> void:
	_escort_active = true
	_escort_remaining = maxi(0, value)
	escort_accepted.emit(_escort_remaining)


## 途中卖掉/投炉了一部分：从待交量里扣。
func sell_escort(amount: int) -> void:
	if not _escort_active or amount <= 0:
		return
	_escort_remaining = maxi(0, _escort_remaining - amount)
	escort_progress.emit(_escort_remaining)
	if _escort_remaining == 0:
		_escort_active = false


## 到交付房提交剩余货物：按剩余价值的 2 倍结算。
func deliver_escort() -> int:
	if not _escort_active:
		return 0
	var payout := _escort_remaining * 2
	_escort_active = false
	_escort_remaining = 0
	escort_delivered.emit(payout)
	return payout


func escort_active() -> bool:
	return _escort_active


func escort_remaining() -> int:
	return _escort_remaining
