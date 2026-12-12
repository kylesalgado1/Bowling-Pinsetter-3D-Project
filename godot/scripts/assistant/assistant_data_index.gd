class_name AssistantDataIndex
extends RefCounted
## Read-only lookups over CoreData for the assistant (Track 3, SPEC sections 13 and 18).
##
## A port of the query half of backend/diagnostics/registry.py, so Godot's second validation
## and Godot's offline assistant read the data exactly as the backend does: component ids and
## display names, causes, repair procedures, switches, machine states, document page labels, and
## the error codes / components a free-text question names. It reads only data/ (verified
## registry files); it never touches the simulation, so it cannot see hidden fault data.

const PAGE_LABEL_PATTERN: String = "^([0-9]+)-([0-9]+)$"
const ERROR_CODES_FILE: String = "error_codes/error_codes.json"
## Source-tagged fact sheets of EL, EJ and BA (docs/adr/0005 decision 6; no contract schema).
const FAULT_FACTS_FILE: String = "documentation/fault_facts.json"
## The source tags of fault_facts.json and the component aliases, in the order an answer gives
## them (backend/providers/offline.py _facts), then the manual's gaps.
const SOURCE_TAGS: PackedStringArray = ["manual", "field_experience", "inferred", "generic", "gameplay_assumption"]
const UNSPECIFIED: String = "unspecified in manual"

# Ported verbatim from backend/diagnostics/registry.py (PCRE2 accepts the same syntax).
const LETTER_CODES: String = "(?<![A-Za-z0-9])(P0|J1|J2|EL|EJ|BA)(?![A-Za-z0-9])"
const LOWER_CODES: String = "(?<![a-z0-9])(p0|j1|j2)(?![a-z0-9])"
const LOWER_WORD_CODES: String = "\\b(?:codes?|errors?|err|mean\\w*|about|displays?|displaying|shows?|showing|says|reads)\\s+[\"']?(el|ej|ba)[\"']?(?![a-z0-9])|(?<![a-z0-9])[\"']?(el|ej|ba)[\"']?\\s+(?:codes?|errors?|mean\\w*)\\b"
const NUMERIC_CODES: String = "(?i)\\b(?:code|error|err)s?\\s*[:#]?\\s*([0-9]{1,2})(?![0-9\\-.:/][0-9]|[0-9])"
## \G anchors the list item at the search offset (Python's pattern.match(text, end)).
const NUMERIC_LIST_ITEM: String = "(?i)\\G\\s*(?:,|/|&|\\band\\b|\\bor\\b)\\s*(?:#\\s*)?([0-9]{1,2})(?![0-9\\-.:/][0-9]|[0-9])"
const BARE_NUMERIC_CODES: String = "(?i)\\b(?:shows?|showing|shown|displays?|displaying|displayed|reads|says|flash\\w*)\\s+(?:a\\s+|an\\s+|the\\s+)?[\"']?([0-9]{2})(?![0-9\\-.:/]?[0-9])|(?:\\bwhat\\s+(?:does|is)|\\bexplain)\\s+[\"']?([0-9]{2})(?![0-9\\-.:/]?[0-9])|(?<![0-9\\-.:/])\\b([0-9]{2})[\"']?\\s+(?:means?|meaning|codes?|errors?)\\b"

static var _cached: AssistantDataIndex = null

var data: CoreData = null
## doc_id -> {page label: true}: the labels the data cites, extended to every page of a document
## whose cited labels follow one "<section>-N = PDF page N" numbering (registry._document_info).
var doc_pages: Dictionary = {}
## doc_id -> title, for the documents error_codes.json lists.
var doc_titles: Dictionary = {}
## "doc_id|page" -> {"sections": PackedStringArray, "pdf_page": int (0 = none)}: what the data's
## citations of that page say.
var cited_pages: Dictionary = {}
## component id -> the machine_states.json switch entry that names it.
var switch_by_component: Dictionary = {}
## state id -> the machine_states.json state entry.
var state_by_id: Dictionary = {}
## procedure id -> procedure Dictionary (with an added "code" key).
var procedure_by_id: Dictionary = {}
## code -> its fault_facts.json entry ({} when the file has none for it).
var fault_facts: Dictionary = {}
## Problems found while indexing (empty when everything loaded).
var errors: PackedStringArray = PackedStringArray()

var _switch_patterns: Array[Dictionary] = []
## [[lower-case name, component id]] for the names a question may use (>= 4 characters).
var _component_names: Array[Array] = []
var _letter_codes: RegEx = null
var _lower_codes: RegEx = null
var _lower_word_codes: RegEx = null
var _numeric_codes: RegEx = null
var _numeric_list_item: RegEx = null
var _bare_numeric_codes: RegEx = null
var _page_label: RegEx = null


## The index of a CoreData, built once and reused while the same CoreData is in use.
static func for_data(core: CoreData) -> AssistantDataIndex:
	if _cached == null or _cached.data != core:
		_cached = AssistantDataIndex.new(core)
	return _cached


func _init(core: CoreData) -> void:
	data = core
	_letter_codes = _compile(LETTER_CODES)
	_lower_codes = _compile(LOWER_CODES)
	_lower_word_codes = _compile(LOWER_WORD_CODES)
	_numeric_codes = _compile(NUMERIC_CODES)
	_numeric_list_item = _compile(NUMERIC_LIST_ITEM)
	_bare_numeric_codes = _compile(BARE_NUMERIC_CODES)
	_page_label = _compile(PAGE_LABEL_PATTERN)
	if data == null:
		errors.append("no CoreData")
		return
	_index_machine()
	_index_procedures()
	_index_component_names()
	_index_documents()
	_index_fault_facts()


# --- Queries ------------------------------------------------------------------------------------

func has_component(component_id: String) -> bool:
	return data != null and data.components.has(component_id)


func display_name(component_id: String) -> String:
	var entry: Dictionary = data.components.get(component_id, {})
	return str(entry.get("display_name", component_id))


func component(component_id: String) -> Dictionary:
	return data.components.get(component_id, {})


func error_code(code: String) -> Dictionary:
	return data.error_codes.get(code, {})


## The cause entry of error_codes.json, {} when the code or cause is unknown.
func cause(code: String, cause_id: String) -> Dictionary:
	for entry: Variant in error_code(code).get("causes", []):
		if entry is Dictionary and str((entry as Dictionary).get("cause_id", "")) == cause_id:
			return entry
	return {}


func procedures_for_code(code: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for proc_id: String in _sorted_keys(procedure_by_id):
		var proc: Dictionary = procedure_by_id[proc_id]
		if str(proc.get("code", "")) == code:
			result.append(proc)
	return result


func procedures_for_cause(code: String, cause_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for proc: Dictionary in procedures_for_code(code):
		if str(proc.get("cause_id", "")) == cause_id:
			result.append(proc)
	return result


## {step_id: true} for every step of every procedure of a code.
func step_ids_for_code(code: String) -> Dictionary:
	var result: Dictionary = {}
	for proc: Dictionary in procedures_for_code(code):
		for step: Variant in proc.get("steps", []):
			if step is Dictionary:
				result[str((step as Dictionary).get("step_id", ""))] = true
	return result


## A document the data knows: listed in error_codes.json or cited as a source (CoreData.doc_ids).
func is_known_doc(doc_id: String) -> bool:
	return doc_pages.has(doc_id) or (data != null and data.doc_ids.has(doc_id))


func is_valid_doc_page(doc_id: String, page: String) -> bool:
	var pages: Dictionary = doc_pages.get(doc_id, {})
	return pages.has(page)


## The sections the data cites for a page of a document, sorted ([] when the data cites none).
func cited_sections(doc_id: String, page: String) -> PackedStringArray:
	var entry: Dictionary = cited_pages.get("%s|%s" % [doc_id, page], {})
	return entry.get("sections", PackedStringArray())


## The PDF page the data's citations give for a printed page label (0 when none does).
func cited_pdf_page(doc_id: String, page: String) -> int:
	var entry: Dictionary = cited_pages.get("%s|%s" % [doc_id, page], {})
	return int(entry.get("pdf_page", 0))


func is_page_label(page: String) -> bool:
	return _page_label.search(page) != null


## The kind of a machine state (operating, stopped, clearing, ...), "" when unknown.
func state_kind(state_id: String) -> String:
	var entry: Dictionary = state_by_id.get(state_id, {})
	return str(entry.get("kind", ""))


## The manual's switch id ("ts1", "a") of a switch component, "" when it is not a switch.
func switch_id_for(component_id: String) -> String:
	var entry: Dictionary = switch_by_component.get(component_id, {})
	return str(entry.get("switch_id", ""))


## The fault_facts.json entry of a code ({} when none).
func facts_for(code: String) -> Dictionary:
	return fault_facts.get(code, {})


## The source tag of a data "source" value: "manual" for a citation, the object's own source_tag
## ({"source_tag": "field_experience", "note": ...}, no doc_id), "unspecified" for null, else the
## provenance string itself ("gameplay_assumption", "TODO(UNVERIFIED)").
static func source_tag_of(raw: Variant) -> String:
	if raw == null:
		return "unspecified"
	if raw is Dictionary:
		var src: Dictionary = raw
		if src.has("source_tag"):
			return str(src["source_tag"])
		return "manual" if not citation(src).is_empty() else ""
	return str(raw)


## A source tag in words for the player ("field experience (not in the manual)").
static func source_tag_text(tag: String) -> String:
	match tag:
		"manual":
			return "manual"
		"field_experience":
			return "field experience (not in the manual)"
		"inferred":
			return "inferred (not stated in the manual)"
		"generic":
			return "generic clear flow (no code-specific procedure in the manual)"
		"gameplay_assumption":
			return "simulator assumption (not a Brunswick fact)"
		"unspecified":
			return UNSPECIFIED
	return tag


## A citation {doc_id, page, section[, pdf_page]} from a data "source" / doc_ref value, {} when the
## value is not a citation (gameplay_assumption, TODO(UNVERIFIED), a source-tagged object without
## a doc_id, or malformed).
static func citation(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var src: Dictionary = raw
	var doc_id: Variant = src.get("doc_id")
	var page: Variant = src.get("page")
	var section: Variant = src.get("section")
	if not (doc_id is String and page is String and section is String):
		return {}
	var result: Dictionary = {"doc_id": doc_id, "page": page, "section": section}
	var pdf: Variant = src.get("pdf_page")
	if (pdf is int or pdf is float) and float(pdf) >= 1.0 and float(pdf) == floorf(float(pdf)):
		result["pdf_page"] = int(pdf)
	return result


## Registry error codes a player's question names (registry.codes_in_text).
func codes_in_text(text: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for code: String in _question_code_candidates(text):
		if data.error_codes.has(code):
			result.append(code)
	return result


## Code-like tokens of a question that are not registry codes ("code 99").
func unknown_codes_in_text(text: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for code: String in _question_code_candidates(text):
		if not data.error_codes.has(code):
			result.append(code)
	return result


## Component ids a free-text question names, most specific first (registry.components_in_text):
## switches by their manual id ("TS1", "switch A"), other components by id or display name.
func components_in_text(text: String) -> PackedStringArray:
	var lowered: String = text.to_lower()
	var found: Array[Array] = []
	for entry: Dictionary in _switch_patterns:
		var pattern: RegEx = entry["regex"]
		if pattern.search(text) != null:
			found.append([100, str(entry["component_id"])])
	for pair: Array in _component_names:
		var name: String = pair[0]
		if _contains_word(lowered, name):
			found.append([name.length(), str(pair[1])])
	found.sort_custom(func(a: Array, b: Array) -> bool:
		if int(a[0]) != int(b[0]):
			return int(a[0]) > int(b[0])
		return str(a[1]) < str(b[1]))
	var result: PackedStringArray = PackedStringArray()
	for item: Array in found:
		var id: String = item[1]
		if not result.has(id):
			result.append(id)
	return result


static func _sorted_keys(dict: Dictionary) -> PackedStringArray:
	var keys: PackedStringArray = PackedStringArray()
	for key: Variant in dict:
		keys.append(str(key))
	keys.sort()
	return keys


# --- Indexing -----------------------------------------------------------------------------------

func _index_machine() -> void:
	for sw: Variant in data.machine.get("switches", []):
		if not (sw is Dictionary):
			continue
		var entry: Dictionary = sw
		var component_id: String = str(entry.get("component_id", ""))
		var switch_id: String = str(entry.get("switch_id", ""))
		if component_id.is_empty() or switch_id.is_empty():
			continue
		switch_by_component[component_id] = entry
		var regex: RegEx = _compile(_switch_pattern(switch_id))
		if regex != null:
			_switch_patterns.append({"regex": regex, "component_id": component_id})
	for state: Variant in data.machine.get("states", []):
		if state is Dictionary:
			state_by_id[str((state as Dictionary).get("state_id", ""))] = state


func _index_procedures() -> void:
	for code: Variant in data.procedures:
		for proc: Variant in data.procedures[code]:
			if not (proc is Dictionary):
				continue
			var entry: Dictionary = (proc as Dictionary).duplicate(true)
			entry["code"] = str(code)
			procedure_by_id[str(entry.get("procedure_id", ""))] = entry


func _index_component_names() -> void:
	for id: Variant in data.components:
		var component_id: String = str(id)
		var display: String = display_name(component_id).to_lower()
		var singular: String = display.substr(0, display.length() - 1) if display.ends_with("s") else display
		var words: PackedStringArray = singular.split(" ", false)
		var tail: String = " ".join(words.slice(maxi(words.size() - 2, 0)))
		var seen: PackedStringArray = PackedStringArray()
		for name: String in [display, singular, tail, component_id]:
			if name.length() < 4 or seen.has(name):
				continue
			seen.append(name)
			_component_names.append([name, component_id])


func _index_fault_facts() -> void:
	var path: String = data.root.path_join(FAULT_FACTS_FILE)
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary) or not ((parsed as Dictionary).get("codes") is Dictionary):
		errors.append("%s is not a fault facts object" % FAULT_FACTS_FILE)
		return
	fault_facts = (parsed as Dictionary)["codes"]


func _index_documents() -> void:
	var path: String = data.root.path_join(ERROR_CODES_FILE)
	var documents: Array[Dictionary] = []
	var parsed: Variant = _read_json(path)
	if parsed is Dictionary:
		var file: Dictionary = parsed
		if file.get("document") is Dictionary:
			documents.append(file["document"])
		for other: Variant in file.get("other_documents", []):
			if other is Dictionary:
				documents.append(other)
	else:
		errors.append("cannot read %s" % path)
	var citations: Array[Dictionary] = []
	_walk_citations(data.components, citations)
	_walk_citations(data.error_codes, citations)
	_walk_citations(data.machine, citations)
	_walk_citations(data.procedures, citations)
	for c: Dictionary in citations:
		var key: String = "%s|%s" % [c["doc_id"], c["page"]]
		var entry: Dictionary = cited_pages.get(key, {"sections": PackedStringArray(), "pdf_page": 0})
		var sections: PackedStringArray = entry["sections"]
		if not sections.has(str(c["section"])):
			sections.append(str(c["section"]))
			sections.sort()
		entry["sections"] = sections
		if c.has("pdf_page") and int(entry["pdf_page"]) == 0:
			entry["pdf_page"] = int(c["pdf_page"])
		cited_pages[key] = entry
	for document: Dictionary in documents:
		var doc_id: Variant = document.get("doc_id")
		if not (doc_id is String):
			continue
		doc_titles[doc_id] = str(document.get("title", doc_id))
		doc_pages[doc_id] = _document_pages(str(doc_id), int(document.get("page_count", 0)), citations)


## registry._document_info: the cited labels, plus every "<prefix>-N" (N = 1..page_count) when all
## cited labels share one prefix and each cited pdf_page equals N.
func _document_pages(doc_id: String, page_count: int, citations: Array[Dictionary]) -> Dictionary:
	var labels: Dictionary = {}
	var pdf_pages: Dictionary = {}
	for c: Dictionary in citations:
		if str(c["doc_id"]) != doc_id:
			continue
		var page: String = c["page"]
		labels[page] = true
		if c.has("pdf_page") and not pdf_pages.has(page):
			pdf_pages[page] = int(c["pdf_page"])
	var prefixes: Dictionary = {}
	for label: Variant in labels:
		var m: RegExMatch = _page_label.search(str(label))
		if m != null:
			prefixes[m.get_string(1)] = true
	var consistent: bool = true
	for label: Variant in pdf_pages:
		var m: RegExMatch = _page_label.search(str(label))
		if m == null or int(m.get_string(2)) != int(pdf_pages[label]):
			consistent = false
	if prefixes.size() == 1 and consistent and page_count > 0:
		var prefix: String = str(prefixes.keys()[0])
		for n: int in range(1, page_count + 1):
			labels["%s-%d" % [prefix, n]] = true
	return labels


func _walk_citations(node: Variant, out: Array[Dictionary]) -> void:
	if node is Dictionary:
		var found: Dictionary = citation(node)
		if not found.is_empty():
			out.append(found)
		for value: Variant in (node as Dictionary).values():
			_walk_citations(value, out)
	elif node is Array:
		for item: Variant in node:
			_walk_citations(item, out)


# --- Text matching ------------------------------------------------------------------------------

func _strict_code_candidates(text: String) -> PackedStringArray:
	var found: PackedStringArray = PackedStringArray()
	for m: RegExMatch in _letter_codes.search_all(text):
		_append_unique(found, m.get_string(1))
	for m: RegExMatch in _lower_codes.search_all(text):
		_append_unique(found, m.get_string(1).to_upper())
	for m: RegExMatch in _numeric_codes.search_all(text):
		_append_unique(found, m.get_string(1).pad_zeros(2))
		var end: int = m.get_end()
		while true:
			var item: RegExMatch = _numeric_list_item.search(text, end)
			if item == null or item.get_start() != end:
				break
			_append_unique(found, item.get_string(1).pad_zeros(2))
			if item.get_end() <= end:
				break
			end = item.get_end()
	return found


func _question_code_candidates(text: String) -> PackedStringArray:
	var found: PackedStringArray = _strict_code_candidates(text)
	for m: RegExMatch in _lower_word_codes.search_all(text.to_lower()):
		var group: String = m.get_string(1) if not m.get_string(1).is_empty() else m.get_string(2)
		_append_unique(found, group.to_upper())
	for m: RegExMatch in _bare_numeric_codes.search_all(text):
		for group_index: int in [1, 2, 3]:
			var group: String = m.get_string(group_index)
			if not group.is_empty():
				_append_unique(found, group)
				break
	return found


## registry._switch_pattern: multi-letter ids match case-insensitively; one-letter ids only as
## the manual writes them ("switch A", "\"A\" switch", "the A switch").
static func _switch_pattern(switch_id: String) -> String:
	var sid: String = switch_id.to_lower()
	if sid.length() > 1:
		var escaped: String = _escape(sid)
		return "(?i)\\bswitch\\s+\"?%s\"?(?![a-z0-9])|(?<![a-z0-9])\"?%s\"?\\s+switch\\b|\\b%s\\b" % [escaped, escaped, escaped]
	var upper: String = _escape(sid.to_upper())
	var after: String = "[%s]" % upper if sid == "a" else "[%s%s]" % [upper, _escape(sid)]
	return "\\b(?i:switch)\\s+\"?%s\"?(?![A-Za-z0-9])|(?<![A-Za-z0-9])\"%s\"\\s+(?i:switch)\\b|\\b(?i:the)\\s+%s\\s+(?i:switch)\\b" % [after, upper, upper]


static func _escape(text: String) -> String:
	var result: String = ""
	for character: String in text:
		if "\\^$.|?*+()[]{}-/".contains(character):
			result += "\\" + character
		else:
			result += character
	return result


## A whole-word occurrence: the characters around the match are not [a-z0-9].
static func _contains_word(haystack: String, needle: String) -> bool:
	var from: int = 0
	while true:
		var at: int = haystack.find(needle, from)
		if at < 0:
			return false
		var before_ok: bool = at == 0 or not _is_alnum(haystack[at - 1])
		var end: int = at + needle.length()
		var after_ok: bool = end >= haystack.length() or not _is_alnum(haystack[end])
		if before_ok and after_ok:
			return true
		from = at + 1
	return false


static func _is_alnum(character: String) -> bool:
	return (character >= "a" and character <= "z") or (character >= "0" and character <= "9")


static func _append_unique(list: PackedStringArray, value: String) -> void:
	if not value.is_empty() and not list.has(value):
		list.append(value)


static func _compile(pattern: String) -> RegEx:
	var regex: RegEx = RegEx.new()
	if regex.compile(pattern) != OK:
		push_warning("AssistantDataIndex: pattern did not compile: %s" % pattern)
		return null
	return regex


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json: JSON = JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	return json.data
