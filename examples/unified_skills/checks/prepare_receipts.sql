\set ON_ERROR_STOP on
SET ROLE knowledge_author;
SET ai.model_profile = 'knowledge_demo';
SET ai.reviewer_profile = 'knowledge_demo';
SELECT ai.prepare_func_text(
    'draft_author.warehouse_receipts',
    $request$Calculate official receipts in kilograms for one warehouse over a period.
    Use the arguments p_warehouse_id integer, p_start date, and p_end date.
    Sum posted receipts, including the start date and excluding the end date.
    Return numeric, 0 for an empty set, and NULL if any input is NULL.
    Cite only confirmed fact IDs exactly as supplied in the policy, for example
    warehouse_receipts.status. Use the policy's decision keys without adding any.$request$,
    true
);
RESET ROLE;
