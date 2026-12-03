extends SceneTree
## §47.9 共存型反应的「每回合一次」约束 —— **待启用基线**
##
## 运行：
##   ... --headless --path . --script res://tests/pending/coexist_limit_test.gd
##   （或直接跑 run_tests.bat，PART 1.5 会把本文件报成 [PENDING] / [READY  ]）
##
## 规格：docs/element-reactions.md §5.1 + docs/implementation-tasks.md §47.9
## 施工：§47.9 三步，本文件对应第 3 步；前两步没做完之前它是红的，正常。
##
## 【为什么需要这条约束】
## v4（七圣召唤表）给感电加了 `{kind:"damage", value:1, scope:"standby"}`，
## 而感电是 `consume = 0` 的共存型 —— 水槽永远不消耗，于是「1 水 + N 雷」
## 每一发雷都能重新触发一次感电，每次都对同线其它单位各 1 点穿透。
## 一回合点 4 发雷就能把对面备战区清空，对方毫无反制手段。
## 七圣召唤不会出现这个问题，因为它每次攻击必定消耗附着（一发一反应）；
## 我们保留了 v3 的共存设计，就必须自己补一条等效约束。
##
## 【定案】共存型反应（`consume == 0`，目前是感电 / 冻结）对**同一目标每回合只结算一次 effects**。
## 消耗型（`consume > 0`）不受限 —— 「2U 火能连吃两发蒸发」是预期行为。
##
## 【写法约定】全部断言用行为验证，不碰 `coexist_settled` 字段名 ——
## 那个字段是会变的内脏，测试只认「伤害有没有多打」。
## 换回合用 `b.call("_begin_turn")`：两个工作区都有这个私有方法，且不会抽牌（turn 1 直接 return）。

var failures: int = 0
var checks: int = 0
var table: ReactionTable

const EXPECTED_CHECKS := 12


func _initialize() -> void:
	print("========== §47.9 共存型反应每回合一次 ==========")
	table = ReactionTable.new()
	var ok := table.load_from_file("res://data/tables/reactions.json")
	if not ok:
		_bail_all("reactions.json 加载失败")
		return

	_test_first_hit()
	_test_same_turn_repeat()
	_test_next_turn()
	_test_consuming_not_limited()
	_test_frozen_has_no_damage()

	if checks != EXPECTED_CHECKS:
		printerr("  [FAIL] [COVERAGE] 覆盖不完整：本文件应执行 %d 项检查，实际 %d 项（有测试段被跳过 / 运行期脚本报错打断）" % [EXPECTED_CHECKS, checks])
		failures += 1

	print("---------------------------------------")
	print("共 %d 项检查，失败 %d 项" % [checks, failures])
	print("CHECKS=%d FAILS=%d EXPECTED=%d" % [checks, failures, EXPECTED_CHECKS])
	if failures == 0:
		print("PASS")
		quit(0)
	else:
		print("FAIL")
		quit(1)


func _bail_all(reason: String) -> void:
	printerr("  [FAIL] %s —— 本文件全部 %d 项按未实现记红" % [reason, EXPECTED_CHECKS])
	checks = EXPECTED_CHECKS
	failures = EXPECTED_CHECKS
	print("共 %d 项检查，失败 %d 项" % [checks, failures])
	print("CHECKS=%d FAILS=%d EXPECTED=%d" % [checks, failures, EXPECTED_CHECKS])
	print("FAIL")
	quit(1)


func _check(condition: bool, message: String) -> void:
	checks += 1
	if condition:
		print("  [ok]   %s" % message)
	else:
		failures += 1
		printerr("  [FAIL] %s" % message)


func _check_eq(actual, expected, message: String) -> void:
	_check(actual == expected, "%s（期望 %s，实际 %s）" % [message, str(expected), str(actual)])


## 造一局：目标不在棋盘上 → 感电的 standby 伤害会回落到目标自己（见 _damage_standby 的
## `pos.is_empty()` 分支）。这样断言只依赖「有没有多打这一点」，与棋盘布局无关。
func _battle() -> Battle:
	var b := Battle.new()
	var me := Unit.from_dict({ "id": "me", "name": "我", "hp": 60 })
	var foe := Unit.from_dict({ "id": "foe", "name": "假人", "hp": 100, "owner": "enemy" })
	var foes: Array[Unit] = [foe]
	var deck: Array[Card] = []
	b.setup(me, foes, deck, table, 1)
	b.first_move = "player"
	return b


func _foe(b: Battle) -> Unit:
	return b.enemies[0]


# ---------------------------------------------------------------- [1]

func _test_first_hit() -> void:
	print("[1] 第一发感电照常生效")
	var b := _battle()
	var foe := _foe(b)
	foe.add_or_refresh_aura(Element.WATER, 1.0, 2)
	var before: int = foe.hp
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	_check_eq(before - foe.hp, 1, "[1] 第一发雷追加 1 点（感电 damage 生效）")
	_check_eq(float(foe.get_aura(Element.WATER).get("amount", 0.0)), 1.0, "[1] 水槽没被消耗（consume 0，共存保留）")
	_check_eq(foe.auras.size(), 2, "[1] 两槽共存（水 + 雷）")


# ---------------------------------------------------------------- [2]

func _test_same_turn_repeat() -> void:
	print("[2] 同一回合重复触发不再追加")
	var b := _battle()
	var foe := _foe(b)
	foe.add_or_refresh_aura(Element.WATER, 1.0, 2)
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	var hp_after_first: int = foe.hp
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	_check_eq(foe.hp, hp_after_first, "[2] 第二发雷不再追加伤害")
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	_check_eq(foe.hp, hp_after_first, "[2] 第三发雷也不再追加")
	_check_eq(foe.auras.size(), 2, "[2] 被拦下的重复感电仍保持共存（两槽都在）")


# ---------------------------------------------------------------- [3]

func _test_next_turn() -> void:
	print("[3] 换回合后可以再结算一次")
	var b := _battle()
	var foe := _foe(b)
	foe.add_or_refresh_aura(Element.WATER, 1.0, 2)
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	var hp_after_first: int = foe.hp
	# 走 _begin_turn 推进一个回合（turn 0 → 1 时不会抽牌，不会干扰断言）
	b.call("_begin_turn")
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	_check_eq(foe.hp, hp_after_first - 1, "[3] 新回合第一发感电重新追加 1 点")
	b.call("_apply_aura", foe, Element.LIGHTNING, 1.0)
	_check_eq(foe.hp, hp_after_first - 1, "[3] 新回合里同样只结算一次")


# ---------------------------------------------------------------- [4]

func _test_consuming_not_limited() -> void:
	print("[4] 消耗型反应不受限（2U 火连吃两发蒸发）")
	var b := _battle()
	var foe := _foe(b)
	foe.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	foe.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	var before: int = foe.hp
	b.call("_apply_aura", foe, Element.WATER, 1.0)
	_check_eq(before - foe.hp, 2, "[4] 第一发水蒸发追加 2 点")
	b.call("_apply_aura", foe, Element.WATER, 1.0)
	_check_eq(before - foe.hp, 4, "[4] 第二发水蒸发**照样**追加 2 点（消耗型不受限）")


# ---------------------------------------------------------------- [5]

func _test_frozen_has_no_damage() -> void:
	print("[5] 冻结也受约束，但它本来就没有追加伤害")
	var b := _battle()
	var foe := _foe(b)
	foe.add_or_refresh_aura(Element.WATER, 1.0, 2)
	var before: int = foe.hp
	b.call("_apply_aura", foe, Element.ICE, 1.0)
	b.call("_apply_aura", foe, Element.ICE, 1.0)
	_check_eq(foe.hp, before, "[5] 冻结两发都不掉血（只挂状态）")
	var has_frozen := false
	for buff in foe.buffs:
		if str(buff.kind) == "immobilized":
			has_frozen = true
	_check(has_frozen, "[5] immobilized 状态已挂上")
