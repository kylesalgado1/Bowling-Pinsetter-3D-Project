"""One conversation about the machines: from a question to checked statements with their sources.

question.py   what is asked: lanes, parts, codes, period and kind of answer
subject.py    what "it", "this error" and "lane 4 then?" mean at this point
gather.py     the routing table: which records, readings and pages answer that, and collecting them
wordings.py   database rows, readings and the game's snapshot as sentences
evidence.py   the numbered pieces, and the fence around causes the player has yet to find
prompt.py     what the language model gets to read, and the shape of its answer
pieces.py     that answer, read while it arrives
checks.py     what a statement must fulfil before anyone sees it
actions.py    the views in the game that an answer may open, built and checked here
memory.py     what was said before
service.py    the steps in order, as a stream of events
"""
