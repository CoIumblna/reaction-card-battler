class_name MakerSchema
extends RefCounted
## 制作工具的「可扩展骨架」——所有「能编辑什么」都写在这里，界面代码不认识任何具体字段。
##
## 为什么要这样拆（用户 2026-12-02 的要求：高度可扩展性）：
##   旧版 unit_maker.gd 把「单位卡有哪些字段」硬编码在 _build_right() / _form_to_card() /
##   _card_to_form() 三个函数里，外加 13 个具名成员变量（_f_cost / _f_attack / _kw_blitz…）。
##   后果：
##     · 加一个字段 → 改 4 处 + 加 1 个成员变量，还得记得在清理/复位时也带上它
##     · 加一种卡型（指令卡）→ 等于重写整个文件
##     · 想再支持「词条表」这种完全不同的东西 → 没有任何复用可能
##
##   现在「什么是可编辑文档」= DOCS 里的一个字典。界面只做三件事：
##     ① 按 fields 造控件  ② 按 fields 读控件  ③ 按 fields 写控件
##   所以：
##     · 加字段      = 在 fields 里加一行字典（界面零改动）
##     · 加一种卡型  = 在 documents() 里加一个字典（连字段表一起写）
##     · 加一整张新表（状态 / 遗物 / 事件 / 英雄…）= 同上，`preview` 选 "text" 即可
##
## 三处必须一起看的约定（改这里之前先读）：
##   1. `key_order` 决定写回 cards.json 时的键顺序 —— 必须与 tools/card_lib.gd 的
##      KEY_ORDER / KEYWORD_KEY_ORDER 一致，否则每存一次就造一次假 diff。
##   2. `filter` / `forced` 让「同一张表里的不同卡型」各管各的：
##      单位卡和指令卡都存在 cards.json 的同一个 cards 数组里，靠 {"type":"unit"} 区分。
##      filter 决定列表里显示谁，forced 决定保存时强制写什么。
##   3. `validate` 只是**路由名字**，真正规则在 tools/card_lib.gd（唯一格式入口）。
##      这里不许出现任何业务判断，否则又会散成两份。

# ---------------------------------------------------------------- 控件类型
# 界面按这个字段决定造什么控件；加新控件类型 = 在 unit_maker.gd 的
# _make_widget() 里加一个 match 分支，字段表这边不用改。
const W_TEXT := "text"        # 单行文本
const W_INT := "int"          # 整数（SpinBox，带上下界）
const W_FLOAT := "float"      # 小数（SpinBox，步长 0.5）
const W_CHOICE := "choice"    # 下拉单选
const W_MULTI := "multi"      # 多选勾选组（写回成数组）
const W_BOOL := "bool"        # 单个勾选（写回成 true/false）
const W_FIXED := "fixed"      # 只读展示（不造控件，值由 forced 决定）
const W_AURAS := "auras"      # 元素盾槽列表编辑器（写回成 [{element,amount,duration}]）

## 下拉/多选的选项来源名。界面用 _resolve_options() 把它们变成 [{value,label}]。
## 加新来源 = 在 unit_maker.gd 的 _resolve_options() 里加一个分支。
const SRC_ELEMENTS := "elements"
const SRC_CARD_ELEMENTS := "card_elements"   # elements + 卡牌专用的 none
const SRC_UNIT_CLASSES := "unit_classes"
const SRC_CARD_KINDS := "card_kinds"
const SRC_TARGETS := "targets"
const SRC_KEYWORDS := "keywords"
const SRC_ELEMENT_KINDS := "element_kinds"


# ================================================================ 文档表

## 所有可编辑的「文档」。**要加新东西就只改这一个函数。**
##
## 每个文档的键：
##   id            文档标识（内部用，别用中文）
##   label         左栏下拉里显示的名字
##   hint          顶部/中栏的说明文字
##   path          JSON 文件路径（res:// 开头）
##   array_key     文件里那个数组的键名（"cards" / "keywords" / …）
##   key_order     写回时的键顺序（与 card_lib.gd 保持一致）
##   filter        列表只显示满足这些字段值的条目（空 = 全部）
##   forced        保存时强制覆盖的字段值（空 = 不覆盖）
##   blank_prefix  新建时自动生成的 id 前缀
##   preview       "card" 用 CardView 画卡面；"text" 用文字摘要
##   validate      校验路由名：unit / order / keyword
##   fields        字段表，见下
##
## 字段（fields 的一项）的键：
##   key      写回 JSON 用的键名
##   label    界面上的中文标签
##   widget   上面 W_* 之一
##   hint     可选，控件下方的小字说明
##   default  可选，新建时的默认值
##   min/max  可选，W_INT / W_FLOAT 的上下界
##   options  可选，W_CHOICE / W_MULTI 的选项来源（SRC_* 字符串）或直接给数组
##   optional 可选，true = 留空就不写进 JSON（比如 aura_amount）
##   omit_if_default 可选，true = 值等于 default 且原条目本来没这个键时**不写**
##                     （用于 limit 这种「缺省即合法、写了就是假 diff」的字段）
static func documents() -> Array:
	return [
		{
			"id": "unit",
			"label": "单位卡",
			"hint": "单位卡：占场面、有攻防、会被打死",
			"path": CardLib.CARDS_PATH,
			"array_key": "cards",
			"key_order": CardLib.KEY_ORDER,
			"filter": {"type": "unit"},
			"forced": {"type": "unit"},
			"blank_prefix": "new_unit_",
			"preview": "card",
			"validate": "unit",
			"fields": [
				{"key": "id", "label": "id（小写字母/数字/下划线）", "widget": W_TEXT, "default": ""},
				{"key": "name", "label": "名字（中文随便写）", "widget": W_TEXT, "default": "新单位"},
				{"key": "type", "label": "类型", "widget": W_FIXED, "default": "unit"},
				{"key": "cost", "label": "费用 cost（1–12）", "widget": W_INT, "min": 1, "max": 12, "default": 1},
				{"key": "element", "label": "元素 element", "widget": W_CHOICE, "options": SRC_CARD_ELEMENTS, "default": "none"},
				{"key": "attack", "label": "攻击 attack（≥0）", "widget": W_INT, "min": 0, "max": 30, "default": 1},
				{"key": "defense", "label": "防御 defense（≥1）", "widget": W_INT, "min": 1, "max": 30, "default": 2},
				{"key": "operation_cost", "label": "行动费 operation_cost", "widget": W_INT, "min": 0, "max": 5, "default": 1},
				{"key": "unit_class", "label": "兵科 unit_class", "widget": W_CHOICE, "options": SRC_UNIT_CLASSES, "default": "infantry"},
				{"key": "keywords", "label": "词条 keywords", "widget": W_MULTI, "options": SRC_KEYWORDS, "default": []},
				{"key": "limit", "label": "上限 limit（每套牌最多几张）", "widget": W_INT, "min": 1, "max": 39, "default": 4, "omit_if_default": true},
				{"key": "count", "label": "牌组张数 count（≤ limit）", "widget": W_INT, "min": 1, "max": 39, "default": 4},
			],
		},
		{
			"id": "order",
			"label": "指令卡",
			"hint": "指令卡：打出即生效、不占场面。kind 决定效果，power 决定数值",
			"path": CardLib.CARDS_PATH,
			"array_key": "cards",
			"key_order": CardLib.KEY_ORDER,
			"filter": {"type": "order"},
			"forced": {"type": "order"},
			"blank_prefix": "new_order_",
			"preview": "text",
			"validate": "order",
			"fields": [
				{"key": "id", "label": "id（小写字母/数字/下划线）", "widget": W_TEXT, "default": ""},
				{"key": "name", "label": "名字（中文随便写）", "widget": W_TEXT, "default": "新指令"},
				{"key": "type", "label": "类型", "widget": W_FIXED, "default": "order"},
				{"key": "cost", "label": "费用 cost（1–12）", "widget": W_INT, "min": 1, "max": 12, "default": 1},
				{"key": "element", "label": "元素 element（打出去会不会引反应）", "widget": W_CHOICE, "options": SRC_CARD_ELEMENTS, "default": "none"},
				{"key": "kind", "label": "效果种类 kind", "widget": W_CHOICE, "options": SRC_CARD_KINDS, "default": "damage"},
				{"key": "power", "label": "效果值 power", "widget": W_INT, "min": 0, "max": 99, "default": 5},
				{"key": "aura_amount", "label": "附着量 aura_amount（留空 = 不写）", "widget": W_FLOAT, "min": 0.0, "max": 5.0, "optional": true, "hint": "1U 普通附着 / 2U 强附着；不是每种指令都要"},
				{"key": "target", "label": "目标 target", "widget": W_CHOICE, "options": SRC_TARGETS, "default": "enemy"},
				{"key": "limit", "label": "上限 limit（每套牌最多几张）", "widget": W_INT, "min": 1, "max": 39, "default": 4, "omit_if_default": true},
				{"key": "count", "label": "牌组张数 count（≤ limit）", "widget": W_INT, "min": 1, "max": 39, "default": 4},
			],
		},
		{
			"id": "keyword",
			"label": "词条",
			"hint": "词条表：卡面显示什么名字、说明文字、有没有真正实装",
			"path": CardLib.KEYWORDS_PATH,
			"array_key": "keywords",
			"key_order": CardLib.KEYWORD_KEY_ORDER,
			"filter": {},
			"forced": {},
			"blank_prefix": "new_keyword_",
			"preview": "text",
			"validate": "keyword",
			"fields": [
				{"key": "id", "label": "id（小写字母/数字/下划线）", "widget": W_TEXT, "default": ""},
				{"key": "name", "label": "显示名（卡面上那个词）", "widget": W_TEXT, "default": "新词条"},
				{"key": "desc", "label": "说明（一句话讲清规则）", "widget": W_TEXT, "default": ""},
				{"key": "implemented", "label": "已实装（false = 只有数据、代码还没认）", "widget": W_BOOL, "default": false},
			],
		},
		{
			"id": "enemy",
			"label": "敌人",
			"hint": "敌人表：血量、攻击、静态免疫（永久、不触发反应）、固有元素盾（M3.6b）",
			"path": CardLib.ENEMIES_PATH,
			"array_key": "enemies",
			"key_order": CardLib.ENEMY_KEY_ORDER,
			"filter": {},
			"forced": {},
			"blank_prefix": "new_enemy_",
			"preview": "text",
			"validate": "enemy",
			"fields": [
				{"key": "id", "label": "id（小写字母/数字/下划线）", "widget": W_TEXT, "default": ""},
				{"key": "name", "label": "名字", "widget": W_TEXT, "default": "新敌人"},
				{"key": "hp", "label": "血量 hp", "widget": W_INT, "min": 1, "max": 999, "default": 24},
				{"key": "attack", "label": "攻击 attack", "widget": W_INT, "min": 0, "max": 99, "default": 4},
				{"key": "immunities", "label": "静态免疫 immunities（永久、不触发反应）", "widget": W_MULTI, "options": SRC_ELEMENTS, "default": []},
				{"key": "auras", "label": "固有元素盾 auras（M3.6b）", "widget": W_AURAS, "hint": "每槽 = 一种元素的护盾。伤害先被它吸收，反应类型决定削盾速度"},
			],
		},
		{
			"id": "element",
			"label": "元素",
			"hint": "元素表：改这里必须同步改 src/core/element.gd，否则战斗时报未知元素",
			"path": CardLib.ELEMENTS_PATH,
			"array_key": "elements",
			"key_order": CardLib.ELEMENT_KEY_ORDER,
			"filter": {},
			"forced": {},
			"blank_prefix": "new_element_",
			"preview": "text",
			"validate": "element",
			"fields": [
				{"key": "id", "label": "id（小写字母，代码里会用它）", "widget": W_TEXT, "default": ""},
				{"key": "name", "label": "显示名（一个字最好）", "widget": W_TEXT, "default": "新元素"},
				{"key": "kind", "label": "种类 kind", "widget": W_CHOICE, "options": SRC_ELEMENT_KINDS, "default": "base"},
				{"key": "duration", "label": "附着持续 duration（回合）", "widget": W_INT, "min": 1, "max": 9, "default": 2},
			],
		},
	]


## 按 id 取文档；找不到返回空字典
static func document(doc_id: String) -> Dictionary:
	for d in documents():
		if str(d.get("id", "")) == doc_id:
			return d
	return {}


## 按文件路径 + 数组键找文档（保存后确定「回哪个文档」时用）
static func document_for(path: String, array_key: String) -> Dictionary:
	for d in documents():
		if str(d.get("path", "")) == path and str(d.get("array_key", "")) == array_key:
			return d
	return {}


## 所有被文档引用的数据文件（去重）。界面启动时一次性读进来，避免每个文档各读一遍。
static func paths() -> Array[String]:
	var out: Array[String] = []
	for d in documents():
		var p := str(d.get("path", ""))
		if p != "" and not out.has(p):
			out.append(p)
	return out


## 这个条目属于哪个文档（靠 filter 匹配）。找不到返回空字典。
static func document_of_entry(entry: Dictionary) -> Dictionary:
	for d in documents():
		if _matches(entry, d.get("filter", {})):
			return d
	return {}


static func _matches(entry: Dictionary, flt: Dictionary) -> bool:
	for k in flt:
		if str(entry.get(k, "")) != str(flt[k]):
			return false
	return true
