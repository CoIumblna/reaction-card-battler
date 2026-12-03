extends SceneTree
## §47 元素反应表改为七圣召唤（v4）验收测试 —— **待启用基线**
##
## 运行：
##   ... --headless --path . --script res://tests/pending/reaction_tcg_test.gd
##   （或直接跑 run_tests.bat，PART 1.5 会把本文件报成 [PENDING] / [READY  ]）
##
## 规格：docs/element-reactions.md（v4）+ docs/implementation-tasks.md §47
## 施工：§47.5 七步，本文件对应第 7 步；前六步没做完之前它是红的，正常。
##
## 【为什么每段都先探测】同 elemental_shield_test：调不存在的函数会抛 SCRIPT ERROR
## 并中断 _initialize，进程挂到超时 → run_tests 报 [HUNG] 而不是 [PENDING]。
## 所以先用 _need() 探方法/字段，不在就记一条红然后 return。
##
## 【七段对应 §47.4 验收表】
##   [1] 数据契约（reactions.json 是 v4）  [2] 主伤害恒等于基础值
##   [3] damage 附加结算                   [4] standby 穿透伤害
##   [5] 结晶护盾给施法方                  [6] 真实出牌路径端到端
##   [7] 老契约不破（免疫/同元素/consume）

var failures: int = 0
var checks: int = 0
var table: ReactionTable

const EXPECTED_CHECKS := 43


func _initialize() -> void:
	print("========== §47 七圣召唤反应表测试 ==========")
	table = ReactionTable.new()
	table.load_from_file("res://data/tables/reactions.json")

	_test_data_contract()
	_test_main_damage_flat()
	_test_damage_effect()
	_test_standby_scope()
	_test_crystallize_shield()
	_test_play_card_path()
	_test_old_contracts()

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


# ---------------------------------------------------------------- 断言 / 造物

func _check(condition: bool, message: String) -> void:
	checks += 1
	if condition:
		print("  [ok]   %s" % message)
	else:
		failures += 1
		printerr("  [FAIL] %s" % message)


func _check_eq(actual, expected, message: String) -> void:
	_check(actual == expected, "%s（期望 %s，实际 %s）" % [message, str(expected), str(actual)])


## 门卫：纯探测，**不计数**。
## 计数为什么必须恒定见 _fx() 上面的说明 —— 门卫一旦计数，
## 「还没实现时少跑几条」就会让 CHECKS 抖动，实现到一半的红基线根本对不上 EXPECTED_CHECKS。
func _need(obj, method: String, section: String) -> bool:
	if obj == null:
		print("  [gate] %s：对象不存在，本段按未实现处理" % section)
		return false
	if not obj.has_method(method):
		print("  [gate] %s：还没有 %s()，本段按未实现处理" % [section, method])
		return false
	return true


func _unit(aura: String = Element.NONE, amount: float = 0.0) -> Unit:
	var u := Unit.from_dict({ "id": "dummy", "name": "木桩", "hp": 100 })
	if aura != Element.NONE and amount > 0.0:
		u.add_or_refresh_aura(aura, amount, Element.aura_duration(aura, amount))
	return u


func _battle() -> Battle:
	var b := Battle.new()
	var me := Unit.from_dict({ "id": "me", "name": "我", "hp": 60 })
	var foes: Array[Unit] = [Unit.from_dict({ "id": "foe", "name": "假人", "hp": 100 })]
	var deck: Array[Card] = []
	b.setup(me, foes, deck, table, 1)
	return b


func _spawn(b: Battle, name: String, owner: String, line: String, idx: int) -> Unit:
	var u := Unit.from_dict({ "id": name, "name": name, "hp": 100, "attack": 1, "owner": owner })
	b.board.place(u, line, idx)
	return u


# ---------------------------------------------------------------- [1] 数据契约

## 取 effects 的第 i 项（越界返回空字典）—— 让断言条数**不随实现进度变化**。
## 这一点很重要：红基线若在「数据还没换」时少跑几条，CHECKS 就会抖动，
## 实现到一半的 CHECKS 数就和 EXPECTED_CHECKS 对不上，红得莫名其妙。
func _fx(act: Dictionary, i: int = 0) -> Dictionary:
	var arr: Array = act.get("effects", [])
	if i < 0 or i >= arr.size():
		return {}
	return arr[i]


func _test_data_contract() -> void:
	print("[1] 数据契约：reactions.json 必须是 v4（无倍率、全固定值）")
	if table == null:
		_check(false, "[1]：反应表加载失败")
		return
	var vapor := table.get_reaction(Element.FIRE, Element.WATER)
	_check_eq(str(vapor.get("name", "")), "蒸发", "[1] 火+水 仍是蒸发")
	_check(not vapor.has("multiplier_by_attacker"), "[1] 蒸发**没有** multiplier_by_attacker（v4 取消倍率）")
	_check_eq((vapor.get("effects", []) as Array).size(), 1, "[1] 蒸发带 1 条 effect")
	_check_eq(str(_fx(vapor).get("kind", "")), "damage", "[1] 蒸发效果是 damage")
	_check_eq(int(round(float(_fx(vapor).get("value", 0.0)))), 2, "[1] 蒸发固定 +2")

	var melt := table.get_reaction(Element.FIRE, Element.ICE)
	_check(not melt.has("multiplier_by_attacker"), "[1] 融化也没有倍率字段")
	_check_eq(int(round(float(_fx(melt).get("value", 0.0)))), 2, "[1] 融化固定 +2")

	var overload := table.get_reaction(Element.FIRE, Element.LIGHTNING)
	_check_eq(int(round(float(_fx(overload).get("value", 0.0)))), 2, "[1] 超载固定 +2")

	var geo := table.get_reaction(Element.FIRE, Element.GEO)
	_check_eq(str(_fx(geo).get("kind", "")), "shield", "[1] 结晶效果是 shield")
	_check_eq(int(round(float(_fx(geo).get("value", 0.0)))), 1, "[1] 结晶 +1 护盾")

	var swirl := table.get_reaction(Element.WIND, Element.FIRE)
	_check_eq(str(_fx(swirl).get("scope", "")), "standby", "[1] 扩散 damage 带 scope=standby")

	var sup := table.get_reaction(Element.ICE, Element.LIGHTNING)
	var has_dd := false
	for e in sup.get("effects", []):
		if str(e.get("kind", "")) == "status" and str(e.get("id", "")) == "defense_down":
			has_dd = true
	_check(not has_dd, "[1] 超导**不再**带 defense_down（七圣召唤表没有这条）")
	_check_eq(str(_fx(sup).get("scope", "")), "standby", "[1] 超导 damage 带 scope=standby")

# ---------------------------------------------------------------- [2] 主伤害恒等

func _test_main_damage_flat() -> void:
	print("[2] 主伤害恒等于基础值（没有任何倍率）")
	var cases := [
		[Element.FIRE, Element.WATER, "火打水"],
		[Element.WATER, Element.FIRE, "水打火"],
		[Element.FIRE, Element.ICE, "火打冰"],
		[Element.ICE, Element.FIRE, "冰打火"],
		[Element.FIRE, Element.LIGHTNING, "雷/火 超载"],
	]
	for c in cases:
		var atk: String = c[0]
		var aura: String = c[1]
		var r := Damage.compute(10, atk, _unit(aura, 1.0), table)
		_check_eq(int(r["damage"]), 10, "[2] %s 主伤害 = 10（不是 ×1.5 / ×2.0）" % str(c[2]))


# ---------------------------------------------------------------- [3] damage 附加

func _test_damage_effect() -> void:
	print("[3] 反应附加伤害要被结算（不再死数据）")
	var b := _battle()
	var foe: Unit = b.enemies[0]
	foe.add_or_refresh_aura(Element.WATER, 1.0, 2)
	var before: int = foe.hp
	b.call("_apply_aura", foe, Element.FIRE, 1.0)
	_check_eq(before - foe.hp, 2, "[3] 蒸发 _apply_aura 额外扣 2 血（100 → 98）")

	var b2 := _battle()
	var foe2: Unit = b2.enemies[0]
	foe2.add_or_refresh_aura(Element.LIGHTNING, 1.0, 2)
	var before2: int = foe2.hp
	b2.call("_apply_aura", foe2, Element.FIRE, 1.0)
	_check_eq(before2 - foe2.hp, 2, "[3] 超载 _apply_aura 额外扣 2 血")

	var b3 := _battle()
	var foe3: Unit = b3.enemies[0]
	foe3.add_or_refresh_aura(Element.ICE, 1.0, 2)
	var before3: int = foe3.hp
	b3.call("_apply_aura", foe3, Element.FIRE, 1.0)
	_check_eq(before3 - foe3.hp, 2, "[3] 融化 _apply_aura 额外扣 2 血")

	# 无反应时不该多扣
	var b4 := _battle()
	var foe4: Unit = b4.enemies[0]
	var before4: int = foe4.hp
	b4.call("_apply_aura", foe4, Element.FIRE, 1.0)
	_check_eq(before4, foe4.hp, "[3] 无反应时不掉血")


# ---------------------------------------------------------------- [4] standby

func _test_standby_scope() -> void:
	print("[4] scope=standby：打目标所在支援线的其它单位（穿透）")
	var b := _battle()
	var hit := _spawn(b, "A", "enemy", "front", 1)
	var b1 := _spawn(b, "B", "enemy", "front", 2)
	var c1 := _spawn(b, "C", "enemy", "front", 3)
	hit.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	b.call("_apply_aura", hit, Element.WIND, 1.0)
	_check_eq(b1.hp, 99, "[4] 扩散波及同线 B（100 → 99）")
	_check_eq(c1.hp, 99, "[4] 扩散波及同线 C（100 → 99）")
	_check_eq(hit.hp, 100, "[4] 扩散**不**打目标自己（它只吃主伤害）")

	# 穿透：不吃 Unit.shield
	var b2 := _battle()
	var hit2 := _spawn(b2, "D", "enemy", "front", 1)
	var e1 := _spawn(b2, "E", "enemy", "front", 2)
	e1.shield = 5
	hit2.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	b2.call("_apply_aura", hit2, Element.WIND, 1.0)
	_check_eq(e1.hp, 99, "[4] 穿透伤害无视 Unit.shield（E 有 5 盾仍掉 1 血）")
	_check_eq(e1.shield, 5, "[4] 穿透伤害不消耗护盾值")

	# 超载是单体，不扩散
	var b3 := _battle()
	var hit3 := _spawn(b3, "F", "enemy", "front", 1)
	var g1 := _spawn(b3, "G", "enemy", "front", 2)
	hit3.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	b3.call("_apply_aura", hit3, Element.LIGHTNING, 1.0)
	_check_eq(g1.hp, 100, "[4] 超载不扩散（G 不掉血）")
	_check_eq(hit3.hp, 98, "[4] 超载只打目标自己（-2）")


# ---------------------------------------------------------------- [5] 结晶护盾

func _test_crystallize_shield() -> void:
	print("[5] 结晶护盾给施法方")
	var b := _battle()
	var src := _spawn(b, "SRC", "player", "player_support", 1)
	var tgt := _spawn(b, "T", "enemy", "front", 1)
	tgt.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	# 第 4 个参数（source）是 §47 才加的。用动态 call 而不是直接调，
	# 否则签名还没改时这里会 Parse Error（整个文件 0 项检查）；
	# 运行时实参个数不对会抛 SCRIPT ERROR 打断 _initialize → run_tests 报 [HUNG]。
	# 所以先用 _need 探 _damage_standby（第 4 步的产物）当门卫，
	# 没实装就仍然跑完这两条断言（会红），保证检查项数恒定。
	var ready := _need(b, "_damage_standby", "[5]")
	if ready:
		b.call("_apply_aura", tgt, Element.GEO, 1.0, src)
	_check_eq(src.shield, 1, "[5] 施法方拿到 1 点护盾")
	_check_eq(tgt.shield, 0, "[5] 被打的目标不拿护盾")


# ---------------------------------------------------------------- [6] 出牌路径

func _test_play_card_path() -> void:
	print("[6] 真实出牌路径：雷击打火附着 = 5 + 2 = 7")
	var b := _battle()
	b.energy = 5
	var foe := _spawn(b, "foe", "enemy", "front", 1)
	foe.add_or_refresh_aura(Element.FIRE, 1.0, 2)
	var thunder := Card.new()
	thunder.id = "thunder_strike"
	thunder.display_name = "雷击"
	thunder.type = "order"
	thunder.kind = "damage"
	thunder.cost = 1
	thunder.power = 5
	thunder.element = Element.LIGHTNING
	thunder.target = "enemy"
	thunder.aura_amount = 1.0
	b.hand.append(thunder)
	var hp_before: int = foe.hp
	_check(b.play_card(thunder, foe), "[6] 雷击打火附着单位成立")
	_check_eq(hp_before - foe.hp, 7, "[6] 实际掉血 7（主伤害 5 + 超载附加 2）")
	_check(_has_log(b, "超载"), "[6] 战报里能看到超载")
	_check_eq(foe.get_aura(Element.FIRE).size(), 0, "[6] 超载 consume 1 把火槽清空")


func _has_log(b: Battle, kw: String) -> bool:
	for line in b.log_lines:
		if str(line).find(kw) >= 0:
			return true
	return false


# ---------------------------------------------------------------- [7] 老契约

func _test_old_contracts() -> void:
	print("[7] 老契约不破：免疫 / 同元素 / consume")
	var r := Damage.compute(10, Element.FIRE, _unit(Element.WATER, 1.0), null)
	_check_eq(int(r["damage"]), 10, "[7] 反应表为 null 时不崩、伤害 = 基础值")
	_check_eq(str(r["reaction"]), "", "[7] 反应表为 null 时无反应")

	var slime := Unit.from_dict({ "id": "s", "name": "火史莱姆", "hp": 20 })
	slime.immunities = [Element.FIRE] as Array[String]
	slime.add_or_refresh_aura(Element.WATER, 1.0, 2)
	var im := Damage.compute(10, Element.FIRE, slime, table)
	_check_eq(int(im["damage"]), 0, "[7] 免疫时伤害为 0")
	_check_eq(str(im["reaction"]), "", "[7] 免疫不触发反应")

	var same := _unit(Element.FIRE, 1.0)
	var sr := Damage.compute(10, Element.FIRE, same, table)
	_check_eq(str(sr["reaction"]), "", "[7] 同元素不反应")
	_check_eq(int(sr["damage"]), 10, "[7] 同元素时伤害 = 基础值")

	_check_eq(float(table.get_reaction(Element.FIRE, Element.WATER).get("consume", 0.0)), 1.0, "[7] 蒸发仍 consume 1U")
	_check_eq(float(table.get_reaction(Element.LIGHTNING, Element.WATER).get("consume", 0.0)), 0.0, "[7] 感电仍 consume 0（共存型）")
