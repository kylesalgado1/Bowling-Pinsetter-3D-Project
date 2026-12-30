class_name Markdown
extends RefCounted
## The little Markdown an answer may contain, as BBCode for a RichTextLabel: headings, lists, bold,
## code and links. Everything else is shown as it was written. Square brackets of the text are made
## harmless first, so no answer can bring BBCode of its own.

static var _patterns: Dictionary[String, RegEx] = {}


static func escape(text: String) -> String:
	return text.replace("[", "[lb]")


static func to_bbcode(text: String) -> String:
	var lines: PackedStringArray = PackedStringArray()
	for raw: String in text.split("\n"):
		var line: String = raw.strip_edges(false, true)
		var heading: RegExMatch = _find("^#{1,6}\\s+(.+)$", line)
		var bullet: RegExMatch = _find("^(\\s*)[-*+]\\s+(.+)$", line)
		var numbered: RegExMatch = _find("^(\\s*)(\\d{1,2})[.)]\\s+(.+)$", line)
		if heading != null:
			lines.append("[b]%s[/b]" % _inline(heading.get_string(1), false))
		elif bullet != null:
			lines.append("%s•  %s" % ["    ".repeat(clampi(1 + (bullet.get_string(1).length() >> 1), 1, 3)), _inline(bullet.get_string(2))])
		elif numbered != null:
			lines.append("    [b]%s[/b]  %s" % [numbered.get_string(2), _inline(numbered.get_string(3))])
		else:
			lines.append(_inline(line))
	return "\n".join(lines)


## The same text without any marks, for the clipboard.
static func plain(text: String) -> String:
	var result: String = _swap("(?m)^#{1,6}\\s+", text, "")
	result = _swap("\\*\\*(.+?)\\*\\*", result, "$1")
	result = _swap("`([^`]+)`", result, "$1")
	return _swap("\\[([^\\]]+)\\]\\([^)\\s]+\\)", result, "$1")


static func _inline(text: String, bold: bool = true) -> String:
	# A link shows its words only. Nothing in an answer opens a page outside the game.
	var result: String = _swap("\\[([^\\]]+)\\]\\([^)\\s]+\\)", text, "$1")
	result = escape(result)
	result = _swap("\\*\\*(.+?)\\*\\*", result, "[b]$1[/b]" if bold else "$1")
	return _swap("`([^`]+)`", result, "[b]$1[/b]" if bold else "$1")


static func _find(pattern: String, text: String) -> RegExMatch:
	return _compiled(pattern).search(text)


static func _swap(pattern: String, text: String, by: String) -> String:
	return _compiled(pattern).sub(text, by, true)


static func _compiled(pattern: String) -> RegEx:
	if not _patterns.has(pattern):
		_patterns[pattern] = RegEx.create_from_string(pattern)
	return _patterns[pattern]
