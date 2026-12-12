"""Provider prompt construction.

The prompt carries only the snapshot's own fields (serialised from the
validated :class:`AssistantContext`, so no key outside the contract can
appear), the retrieved chunks, and fixed rules. Hidden fault data never
reaches this module because the request model forbids it.
"""

from __future__ import annotations

import json

from backend.assistant.policy import AssistancePolicy
from backend.providers.base import ProviderPrompt
from backend.retrieval.chunks import CONTEXT_CHUNK_ID, Chunk
from backend.schemas.models import AssistantContext

NOT_SUPPORTED = "not supported by available documentation."

SYSTEM_INSTRUCTION = f"""You are the mechanic assistant inside a Brunswick GS-Series pinsetter training simulator.
You explain and you request visualisations. You never decide anything.

Rules:
1. Every technical statement must cite the chunk_ids of the SOURCES that support it. Cite only chunk_ids listed in SOURCES.
2. Statements about the player's current game state (display, sensor readings, progress, verification status) cite "{CONTEXT_CHUNK_ID}" together with the source chunk that explains them. A statement citing only "{CONTEXT_CHUNK_ID}" is discarded.
3. Never invent definitions, components, causes, procedures, page numbers or measurements. If the SOURCES do not answer, say "{NOT_SUPPORTED}"
4. Never claim a repair is done or successful. Only the simulator verifies repairs; report its verification_status.
5. Never change machine state, never move the player or mechanical parts, never perform repairs, never bypass safety.
6. Respect the permissions in CONTEXT. Do not name a root cause unless it is in confirmed_root_cause or revealed_fault.
7. Commands come only from this closed set (JSON objects):
   {{"type":"focus_camera","component_id":ID}}
   {{"type":"highlight","component_ids":[ID,...],"role":"suspected"|"repair_step"|"selected"}}
   {{"type":"show_info","component_id":ID}}
   {{"type":"show_repair_step","step_id":STEP_ID}}
   {{"type":"demonstrate_normal_operation","component_id":ID}}
   {{"type":"show_doc_reference","doc_id":DOC_ID,"page":"6-12"}}
   {{"type":"clear_highlights"}}
   Use only component ids, step ids and document pages that appear in CONTEXT or SOURCES.
8. FAULT FACTS: a SOURCES entry whose id starts with "fact:" or "unspecified:" is tagged with where it comes from.
   Say so in the statement, and never present one kind as another:
   - [MANUAL ...]: you may say "the manual says".
   - [FIELD EXPERIENCE]: say "from field experience"; it is not in any manual.
   - [INFERRED]: say it is inferred; no manual states it.
   - [GENERIC]: say it is the generic clear flow, not a code-specific procedure.
   - [SIMULATOR ASSUMPTION]: say it is how the simulator models it.
   - [UNSPECIFIED IN MANUAL]: say "unspecified in manual" and do not guess.
9. Answer with JSON only, exactly this shape:
   {{"statements":[{{"text":"...","chunk_ids":["..."]}}],"commands":[...]}}
   Keep statements short and in plain English. At most 6 statements."""


FACT_TAG_LABELS: dict[str, str] = {
    "field_experience": "FIELD EXPERIENCE",
    "inferred": "INFERRED",
    "generic": "GENERIC",
    "gameplay_assumption": "SIMULATOR ASSUMPTION",
    "unspecified": "UNSPECIFIED IN MANUAL",
}


def _chunk_line(chunk: Chunk) -> str:
    if chunk.chunk_id == CONTEXT_CHUNK_ID:
        return f"[{chunk.chunk_id}] {chunk.text}"
    if chunk.kind == "fault_fact":
        if chunk.source_tag == "manual":
            where = f"{chunk.doc_id} p.{chunk.page}" if chunk.is_document_chunk else "manual, page not yet located"
            label = f"MANUAL, {where}"
        else:
            label = FACT_TAG_LABELS.get(chunk.source_tag, chunk.source_tag.upper())
        return f"[{chunk.chunk_id}] [{label}] {chunk.codes[0] if chunk.codes else ''}: {chunk.text}"
    return f"[{chunk.chunk_id}] ({chunk.doc_id} p.{chunk.page}, {chunk.section}) {chunk.title}\n{chunk.text}"


def context_json(context: AssistantContext) -> str:
    """The snapshot exactly as validated and as sent: every key of the contract, and for
    inspected components only the fields the player actually observed."""
    return json.dumps(context.model_dump(mode="json", exclude_unset=True), sort_keys=True, indent=1)


def permission_notes(policy: AssistancePolicy) -> str:
    perms = policy.context.permissions
    lines = [f"assistance_level: {policy.context.assistance_level}"]
    if perms.highlight_suspects and policy.suspect_component_ids:
        lines.append(
            "highlight role 'suspected' allowed only for: " + ", ".join(sorted(policy.suspect_component_ids))
        )
    else:
        lines.append("highlight role 'suspected' is not allowed.")
    if perms.step_guidance and policy.allowed_step_ids:
        lines.append("show_repair_step allowed only for step ids: " + ", ".join(sorted(policy.allowed_step_ids)))
        lines.append(
            "highlight role 'repair_step' allowed only for: " + ", ".join(sorted(policy.repair_target_ids))
        )
    else:
        lines.append("Repair step guidance is not allowed: do not describe repair steps or use show_repair_step.")
    if not perms.auto_camera:
        lines.append(
            "focus_camera, show_info and demonstrate_normal_operation are allowed only for: "
            + (", ".join(sorted(policy.player_focus_ids)) or "nothing")
        )
    return "\n".join(lines)


def build_prompt(
    question: str,
    context: AssistantContext,
    chunks: tuple[Chunk, ...],
    policy: AssistancePolicy,
) -> ProviderPrompt:
    sources = "\n\n".join(_chunk_line(c) for c in chunks)
    user_prompt = (
        f"QUESTION:\n{question}\n\n"
        f"CONTEXT (simulator snapshot, JSON):\n{context_json(context)}\n\n"
        f"PERMISSIONS:\n{permission_notes(policy)}\n\n"
        f"SOURCES:\n{sources}\n"
    )
    return ProviderPrompt(
        system_instruction=SYSTEM_INSTRUCTION,
        user_prompt=user_prompt,
        question=question,
        context=context,
        chunks=chunks,
    )
