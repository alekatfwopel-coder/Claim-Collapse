class_name Parchment
extends RefCounted
## The parchment look: colours, fonts, a shared Theme, and symbol chips.
## Everything is drawn in code so there are no image assets to manage yet.

const PAPER := Color("#ecdcb4")
const PAPER_DARK := Color("#d9c393")
const PAPER_LIGHT := Color("#f6ecd2")
const INK := Color("#2b2117")
const INK_SOFT := Color("#5a4632")
const SEA := Color("#9fb3a8")
const SEA_DEEP := Color("#7f9a90")
const LAKE := Color("#a9bfb6")
const RIVER := Color("#56756c")
const WAX := Color("#9c2a22")
const GOLD := Color("#b8892b")
const PLAYER := Color("#2f5d8a")      # Valdoro blue ink
const RIVAL := Color("#9c2a22")       # rival red wax
const INDEPENDENT := Color("#6d4c86")
const NEUTRAL := Color("#f3e8cc")

const BIOME_TINT := {
	"archipelago": Color("#d6d29c"),
	"jungle": Color("#bfc68f"),
	"great_river": Color("#d8cf9c"),
	"desert": Color("#ead2a0"),
	"frozen_frontier": Color("#dcdcce"),
}

## Symbol chips: short label and colour.
const SYMBOLS := {
	"ship": ["Ship", Color("#3c6b8c")],
	"boat": ["Boat", Color("#4f8a8b")],
	"wagon": ["Wagon", Color("#7a5a36")],
	"settler": ["Settler", Color("#5d7d3a")],
	"musket": ["Musket", Color("#7d2f2a")],
	"cannon": ["Cannon", Color("#3d3d3d")],
	"raid": ["Raid", Color("#8a3d6b")],
	"coin1": ["1 Gold", Color("#a9802a")],
	"coin2": ["2 Gold", Color("#a9802a")],
	"fur": ["Fur", Color("#8a6a4a")],
	"sugar": ["Sugar", Color("#9b8f80")],
	"spice": ["Spice", Color("#b0602a")],
	"silver": ["Silver", Color("#7d8a96")],
}

static var _font: Font
static var _bold: Font
static var _theme: Theme


static func font() -> Font:
	if _font == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Georgia", "Palatino Linotype", "Book Antiqua", "DejaVu Serif", "Liberation Serif", "serif"])
		_font = f
	return _font


static func bold() -> Font:
	if _bold == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Georgia", "Palatino Linotype", "Book Antiqua", "DejaVu Serif", "Liberation Serif", "serif"])
		f.font_weight = 700
		_bold = f
	return _bold


static func box(bg: Color, border: Color = INK_SOFT, width: int = 2, radius: int = 4, pad: int = 8) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(pad)
	s.shadow_color = Color(0, 0, 0, 0.18)
	s.shadow_size = 2
	return s


static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = 16
	for k in ["Label", "Button", "RichTextLabel", "LineEdit"]:
		t.set_color("font_color", k, INK)
	t.set_color("default_color", "RichTextLabel", INK)
	t.set_color("font_hover_color", "Button", Color.BLACK)
	t.set_color("font_pressed_color", "Button", Color.BLACK)
	t.set_color("font_disabled_color", "Button", Color(INK, 0.4))
	t.set_stylebox("normal", "Button", box(PAPER_LIGHT, INK_SOFT, 2, 4, 6))
	t.set_stylebox("hover", "Button", box(Color("#fff6dc"), GOLD, 2, 4, 6))
	t.set_stylebox("pressed", "Button", box(PAPER_DARK, INK, 2, 4, 6))
	t.set_stylebox("disabled", "Button", box(Color(PAPER_LIGHT, 0.5), Color(INK_SOFT, 0.4), 2, 4, 6))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_stylebox("panel", "PanelContainer", box(PAPER_LIGHT, INK_SOFT, 2, 6, 10))
	t.set_stylebox("panel", "Panel", box(PAPER_LIGHT, INK_SOFT, 2, 6, 10))
	t.set_color("font_color", "TooltipLabel", INK)
	t.set_stylebox("panel", "TooltipPanel", box(PAPER_LIGHT, INK, 2, 4, 8))
	t.set_stylebox("normal", "RichTextLabel", StyleBoxEmpty.new())
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	_theme = t
	return t


static func label(text: String, size: int = 16, color: Color = INK, use_bold: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if use_bold:
		l.add_theme_font_override("font", bold())
	return l


static func button(text: String, size: int = 16) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", size)
	return b


## Draws a symbol chip at `pos` on any CanvasItem; returns its width.
static func draw_chip(ci: CanvasItem, pos: Vector2, sym: String, size: int = 12) -> float:
	var info: Array = SYMBOLS.get(sym, [sym.capitalize(), INK_SOFT])
	var text: String = info[0]
	var col: Color = info[1]
	var w := font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + 10
	var r := Rect2(pos, Vector2(w, size + 6))
	ci.draw_rect(r, col)
	ci.draw_rect(r, INK, false, 1.0)
	ci.draw_string(bold(), pos + Vector2(5, size + 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, PAPER_LIGHT)
	return w


static func symbol_words(syms: Array) -> String:
	var parts: Array = []
	for s in syms:
		parts.append(SYMBOLS.get(s, [s])[0])
	return ", ".join(parts)


static func owner_color(owner) -> Color:
	if owner is int:
		return PLAYER if owner == 0 else RIVAL
	if owner is String:
		return INDEPENDENT
	return NEUTRAL
