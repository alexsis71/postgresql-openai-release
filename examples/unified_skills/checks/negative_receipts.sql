\set ON_ERROR_STOP on
-- Run in the disposable warehouse demo before creating the managed function.
-- This candidate wrongly counts unposted receipts.
SET ROLE knowledge_author;
CREATE FUNCTION draft_author.warehouse_receipts(
    p_warehouse_id integer, p_start date, p_end date
) RETURNS numeric
LANGUAGE SQL STABLE STRICT SECURITY INVOKER
BEGIN ATOMIC
    SELECT COALESCE(SUM(quantity), 0)
    FROM material.operation
    WHERE warehouse_id = p_warehouse_id
      AND operation_date >= p_start AND operation_date < p_end
      AND operation_type = 'receipt';
END;
RESET ROLE;