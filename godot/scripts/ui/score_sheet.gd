class_name ScoreSheet
extends HBoxContainer
## The ten-frame score sheet of the bowling HUD. It only shows what the lane's Scoring reports
## (frame_marks, running_total, current_frame): ten-pin regulation scoring, not a Brunswick fact,
## and nothing here computes a score.
##
## Each frame is a cell: the frame number, its mark boxes (two in frames 1-9, three in the tenth)
## and the running total once the frame is final. A strike in frames 1-9 is drawn in the second
## box, as on a printed sheet. The whole sheet ignores the mouse (it never blocks a click-throw).

const CELL_WIDTH: int = 58
const TENTH_CELL_WIDTH: int = 84
const BOX_WIDTH: int = 21
const CURRENT_COLOR: Color = UiTheme.TEXT_COLOR

var _headers: Array[Label] = []
var _cells: Array[InkBox] = []
## Mark boxes, flat: frame f (1..9) uses indexes 2(f-1) and 2(f-1)+1, the tenth uses 18, 19, 20.
var _boxes: Array[Label] = []
var _totals: Array[Label] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override(&"separation", -1)
	for frame: int in range(1, Scoring.FRAME_COUNT + 1):
		add_child(_build_cell(frame))


## Shows the given game (null clears the sheet).
func refresh(scoring: Scoring) -> void:
	var complete: bool = scoring != null and scoring.is_complete()
	var current: int = scoring.current_frame() if scoring != null else 0
	for frame: int in range(1, Scoring.FRAME_COUNT + 1):
		var marks: PackedStringArray = scoring.frame_marks(frame) if scoring != null else PackedStringArray()
		var boxes: Array[Label] = _frame_boxes(frame)
		for box: Label in boxes:
			box.text = ""
		if frame < Scoring.FRAME_COUNT and marks.size() == 1 and marks[0] == Scoring.MARK_STRIKE:
			boxes[1].text = Scoring.MARK_STRIKE
		else:
			for i: int in mini(marks.size(), boxes.size()):
				boxes[i].text = marks[i]
		var running: int = scoring.running_total(frame) if scoring != null else -1
		_totals[frame - 1].text = str(running) if running >= 0 else ""
		var is_current: bool = frame == current and not complete
		_headers[frame - 1].add_theme_color_override(&"font_color", CURRENT_COLOR if is_current else UiTheme.DIM_TEXT_COLOR)
		var cell: InkBox = _cells[frame - 1]
		cell.border_color = CURRENT_COLOR if is_current else UiTheme.PANEL_BORDER
		cell.bg_color = UiTheme.PANEL_COLOR.lerp(CURRENT_COLOR, 0.15) if is_current else UiTheme.PANEL_COLOR


## The marks shown for a frame, joined ("X", "7/", "9-", "XX5"); "" for an unplayed frame.
func marks_text(frame: int) -> String:
	if frame < 1 or frame > Scoring.FRAME_COUNT:
		return ""
	var text: String = ""
	for box: Label in _frame_boxes(frame):
		text += box.text
	return text


## The running total shown under a frame ("" until the frame is final).
func total_text(frame: int) -> String:
	if frame < 1 or frame > Scoring.FRAME_COUNT:
		return ""
	return _totals[frame - 1].text


func _frame_boxes(frame: int) -> Array[Label]:
	var start: int = (frame - 1) * 2
	var count: int = 3 if frame == Scoring.FRAME_COUNT else 2
	return _boxes.slice(start, start + count)


func _build_cell(frame: int) -> PanelContainer:
	var cell: PanelContainer = PanelContainer.new()
	cell.name = "Frame%d" % frame
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.custom_minimum_size = Vector2(TENTH_CELL_WIDTH if frame == Scoring.FRAME_COUNT else CELL_WIDTH, 0.0)
	var style: InkBox = UiTheme.panel_box()
	style.set_content_margin_all(0)
	cell.add_theme_stylebox_override(&"panel", style)
	_cells.append(style)
	var column: VBoxContainer = VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 1)
	cell.add_child(column)
	var header: Label = UiTheme.label(str(frame), UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_headers.append(header)
	# As on a printed sheet: the frame's number and, flush in the corner, the boxes for its balls.
	var row: HBoxContainer = HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override(&"separation", 0)
	row.add_child(header)
	column.add_child(row)
	var count: int = 3 if frame == Scoring.FRAME_COUNT else 2
	for i: int in count:
		var box: Label = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.FONT_SIZE)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.custom_minimum_size = Vector2(BOX_WIDTH, 0.0)
		box.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var mark: InkBox = InkBox.new()
		mark.bg_color = Color.TRANSPARENT
		mark.border_color = UiTheme.PANEL_BORDER
		mark.border = [1, 0, 0, 1]
		box.add_theme_stylebox_override(&"normal", mark)
		row.add_child(box)
		_boxes.append(box)
	var total: Label = UiTheme.label("", UiTheme.TEXT_COLOR, 20)
	total.add_theme_font_override(&"font", UiTheme.bold_font())
	total.custom_minimum_size.y = 32.0
	total.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	total.mouse_filter = Control.MOUSE_FILTER_IGNORE
	total.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(total)
	_totals.append(total)
	return cell
