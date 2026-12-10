/*-------------------------------------------------------------------------
 * ai_fdw: minimal read-only FDW handler over the ai_fdw Transport Core.
 * Resources: 'models' (GET /models) and 'structured_query' (LLM extraction).
 * No HTTP at plan time or plain EXPLAIN; rows materialized once per scan
 * and reused on ReScan. No pushdown, no parallel, no modification.
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/htup_details.h"
#include "access/tupdesc.h"
#include "catalog/pg_type.h"
#include "commands/defrem.h"
#include "executor/spi.h"
#include "executor/tuptable.h"
#include "foreign/fdwapi.h"
#include "foreign/foreign.h"
#include "fmgr.h"
#include "funcapi.h"
#include "nodes/makefuncs.h"
#include "nodes/pg_list.h"
#include "optimizer/pathnode.h"
#include "optimizer/planmain.h"
#include "optimizer/restrictinfo.h"
#include "parser/parsetree.h"
#include "utils/builtins.h"
#include "utils/jsonb.h"
#include "utils/lsyscache.h"
#include "utils/memutils.h"
#include "utils/rel.h"

PG_MODULE_MAGIC;

typedef struct AiFdwOptions
{
	char	   *server_name;
	char	   *resource;
	char	   *source;
	char	   *profile;
	char	   *skill;
	char	   *instruction;
} AiFdwOptions;

/* Fixed trusted extraction engine; never taken from user table options. */
#define AI_SQ_ENGINE "ai._llm_query_foreign"

typedef struct AiFdwScanState
{
	AiFdwOptions opts;
	TupleDesc	out_desc;
	HeapTuple  *rows;
	int			row_count;
	int			next_row;
	bool		fetched;
	bool		explain_only;
} AiFdwScanState;

static char *
opt_value(List *options, const char *name, char *def)
{
	ListCell   *lc;

	foreach(lc, options)
	{
		DefElem    *d = (DefElem *) lfirst(lc);

		if (strcmp(d->defname, name) == 0)
			return defGetString(d);
	}
	return def;
}

static AiFdwOptions
get_options(Oid foreigntableid)
{
	ForeignTable *table = GetForeignTable(foreigntableid);
	ForeignServer *server = GetForeignServer(table->serverid);
	AiFdwOptions o;

	o.server_name = pstrdup(server->servername);
	o.resource = pstrdup(opt_value(table->options, "resource", "models"));
	o.source = pstrdup(opt_value(table->options, "source", ""));
	o.profile = pstrdup(opt_value(table->options, "profile", ""));
	o.skill = pstrdup(opt_value(table->options, "skill", ""));
	o.instruction = pstrdup(opt_value(table->options, "instruction", ""));
	return o;
}

/* Materialize 'models' rows by shaping the transport JSON in SQL, so the
 * result already matches the foreign table descriptor (missing -> NULL). */
static void
materialize_models(AiFdwScanState *state, TupleDesc desc, MemoryContext cxt)
{
	StringInfoData sql;
	int			i;
	int			ret;
	MemoryContext old;

	initStringInfo(&sql);
	appendStringInfoString(&sql, "SELECT ");
	for (i = 0; i < desc->natts; i++)
	{
		Form_pg_attribute att = TupleDescAttr(desc, i);

		if (i > 0)
			appendStringInfoString(&sql, ", ");
		if (att->attisdropped)
			appendStringInfo(&sql, "NULL::text AS %s",
							 quote_identifier(NameStr(att->attname)));
		else
			appendStringInfo(&sql, "(e->>%s)::%s AS %s",
							 quote_literal_cstr(NameStr(att->attname)),
							 format_type_with_typemod(att->atttypid, att->atttypmod),
							 quote_identifier(NameStr(att->attname)));
	}
	appendStringInfo(&sql, " FROM jsonb_array_elements(ai_fdw.models(%s) -> 'data') AS e",
					 quote_literal_cstr(state->opts.server_name));

	ret = SPI_execute(sql.data, true, 0);
	if (ret != SPI_OK_SELECT)
		elog(ERROR, "ai_fdw: models transport failed");

	old = MemoryContextSwitchTo(cxt);
	state->rows = palloc(SPI_processed * sizeof(HeapTuple));
	for (i = 0; i < (int) SPI_processed; i++)
		state->rows[i] = heap_copytuple(SPI_tuptable->vals[i]);
	state->row_count = SPI_processed;
	state->out_desc = desc;
	MemoryContextSwitchTo(old);
}

/* Materialize 'structured_query' rows via the configured engine function. */
static void
materialize_structured(AiFdwScanState *state, TupleDesc desc, MemoryContext cxt)
{
	StringInfoData sql;
	StringInfoData args;
	StringInfoData schema;
	int			i;
	int			ret;
	MemoryContext old;

	initStringInfo(&args);
	appendStringInfoString(&args, "jsonb_build_object(");
	appendStringInfo(&args, "'source',%s", quote_literal_cstr(state->opts.source));
	appendStringInfo(&args, ",'profile',%s", quote_literal_cstr(state->opts.profile));
	/* The declared FOREIGN SERVER is the authoritative destination (IR03). */
	appendStringInfo(&args, ",'server',%s", quote_literal_cstr(state->opts.server_name));
	if (state->opts.skill[0])
		appendStringInfo(&args, ",'skill',%s", quote_literal_cstr(state->opts.skill));
	if (state->opts.instruction[0])
		appendStringInfo(&args, ",'instruction',%s", quote_literal_cstr(state->opts.instruction));
	appendStringInfoString(&args, ")");

	/* Build the required schema with the PostgreSQL JSON API (proper escaping).
	 * Only active columns are extracted; base type names match the whitelist. */
	initStringInfo(&schema);
	appendStringInfoString(&schema, "jsonb_build_array(");
	for (i = 0; i < desc->natts; i++)
	{
		Form_pg_attribute att = TupleDescAttr(desc, i);

		if (att->attisdropped)
			continue;
		if (schema.len > strlen("jsonb_build_array("))
			appendStringInfoString(&schema, ",");
		appendStringInfo(&schema, "jsonb_build_object('name',%s,'type',%s)",
						 quote_literal_cstr(NameStr(att->attname)),
						 quote_literal_cstr(format_type_be(att->atttypid)));
	}
	appendStringInfoString(&schema, ")");

	/* Inner engine call produces the active columns with their typmods. */
	initStringInfo(&sql);
	appendStringInfo(&sql, "SELECT * FROM %s(%s, %s::jsonb) AS t(",
					 AI_SQ_ENGINE, args.data, schema.data);
	for (i = 0; i < desc->natts; i++)
	{
		Form_pg_attribute att = TupleDescAttr(desc, i);

		if (att->attisdropped)
			continue;
		if (sql.len > 0 && sql.data[sql.len - 1] != '(')
			appendStringInfoString(&sql, ", ");
		appendStringInfo(&sql, "%s %s",
						 quote_identifier(NameStr(att->attname)),
						 format_type_with_typemod(att->atttypid, att->atttypmod));
	}
	appendStringInfoString(&sql, ")");

	/* Outer projection restores the physical descriptor layout: dropped
	 * columns become NULL placeholders so the SPI tuple matches the slot. */
	{
		StringInfoData inner;
		int			j;

		initStringInfo(&inner);
		appendStringInfoString(&inner, sql.data);
		resetStringInfo(&sql);
		appendStringInfoString(&sql, "SELECT ");
		for (j = 0; j < desc->natts; j++)
		{
			Form_pg_attribute att = TupleDescAttr(desc, j);

			if (j > 0)
				appendStringInfoString(&sql, ", ");
			if (att->attisdropped)
				appendStringInfo(&sql, "NULL::text AS %s",
								 quote_identifier(NameStr(att->attname)));
			else
				appendStringInfo(&sql, "sub.%s",
								 quote_identifier(NameStr(att->attname)));
		}
		appendStringInfo(&sql, " FROM (%s) sub", inner.data);
		pfree(inner.data);
	}

	ret = SPI_execute(sql.data, true, 0);
	if (ret != SPI_OK_SELECT)
		elog(ERROR, "ai_fdw: structured_query engine failed");

	old = MemoryContextSwitchTo(cxt);
	state->rows = palloc(SPI_processed * sizeof(HeapTuple));
	for (i = 0; i < (int) SPI_processed; i++)
		state->rows[i] = heap_copytuple(SPI_tuptable->vals[i]);
	state->row_count = SPI_processed;
	state->out_desc = desc;
	MemoryContextSwitchTo(old);
}

static void
do_fetch(AiFdwScanState *state, TupleDesc desc, MemoryContext cxt)
{
	int			ret;

	ret = SPI_connect();
	if (ret != SPI_OK_CONNECT)
		elog(ERROR, "ai_fdw: SPI_connect failed");
	if (strcmp(state->opts.resource, "models") == 0)
		materialize_models(state, desc, cxt);
	else if (strcmp(state->opts.resource, "structured_query") == 0)
		materialize_structured(state, desc, cxt);
	else
		elog(ERROR, "ai_fdw: unknown resource %s", state->opts.resource);
	SPI_finish();
	state->fetched = true;
}

/* ---- FDW callbacks ---- */

static void
aiGetForeignRelSize(PlannerInfo *root, RelOptInfo *baserel, Oid foreigntableid)
{
	baserel->rows = 1000;
	baserel->fdw_private = list_make1(makeInteger((int) foreigntableid));
}

static void
aiGetForeignPaths(PlannerInfo *root, RelOptInfo *baserel, Oid foreigntableid)
{
	add_path(baserel, (Path *)
			 create_foreignscan_path(root, baserel,
									 NULL,	/* default pathtarget */
									 baserel->rows,
#if PG_VERSION_NUM >= 180000
									 0,		/* disabled_nodes (PG18+) */
#endif
									 0,		/* startup cost */
									 1000,	/* total cost */
									 NIL,	/* no pathkeys */
									 NULL,	/* no required outer */
									 NULL,	/* no fdw_outerpath */
									 NIL,	/* no fdw_restrictinfo */
									 NIL));	/* no fdw_private */
}

static ForeignScan *
aiGetForeignPlan(PlannerInfo *root, RelOptInfo *baserel, Oid foreigntableid,
				 ForeignPath *best_path, List *tlist, List *scan_clauses,
				 Plan *outer_plan)
{
	Index		scan_relid = baserel->relid;

	scan_clauses = extract_actual_clauses(scan_clauses, false);

	return make_foreignscan(tlist, scan_clauses, scan_relid,
							NIL,	/* no expressions evaluated by FDW */
							NIL,	/* no fdw_private */
							NIL,	/* no fdw_scan_tlist */
							NIL,	/* no fdw_recheck_quals */
							outer_plan);
}

static void
aiBeginForeignScan(ForeignScanState *node, int eflags)
{
	AiFdwScanState *state;
	ForeignScan *fsplan = (ForeignScan *) node->ss.ps.plan;
	RangeTblEntry *rte;

	state = palloc0(sizeof(AiFdwScanState));
	rte = rt_fetch(fsplan->scan.scanrelid, node->ss.ps.state->es_range_table);
	state->opts = get_options(rte->relid);
	state->explain_only = (eflags & EXEC_FLAG_EXPLAIN_ONLY) != 0;
	state->fetched = false;
	state->rows = NULL;
	state->row_count = 0;
	state->next_row = 0;
	node->fdw_state = state;
}

static TupleTableSlot *
aiIterateForeignScan(ForeignScanState *node)
{
	AiFdwScanState *state = node->fdw_state;
	TupleTableSlot *slot = node->ss.ss_ScanTupleSlot;
	Relation	rel = node->ss.ss_currentRelation;
	TupleDesc	desc = RelationGetDescr(rel);

	if (state->explain_only)
		return ExecClearTuple(slot);

	if (!state->fetched)
		do_fetch(state, desc, node->ss.ps.state->es_query_cxt);

	if (state->next_row >= state->row_count)
		return ExecClearTuple(slot);

	ExecStoreHeapTuple(state->rows[state->next_row++], slot, false);
	return slot;
}

static void
aiReScanForeignScan(ForeignScanState *node)
{
	AiFdwScanState *state = node->fdw_state;

	/* Reuse materialized rows; no re-extraction for unchanged parameters. */
	state->next_row = 0;
}

static void
aiEndForeignScan(ForeignScanState *node)
{
	AiFdwScanState *state = node->fdw_state;
	int			i;

	if (state->rows)
	{
		for (i = 0; i < state->row_count; i++)
			if (state->rows[i])
				heap_freetuple(state->rows[i]);
		pfree(state->rows);
	}
	pfree(state);
	node->fdw_state = NULL;
}

PG_FUNCTION_INFO_V1(ai_fdw_handler);
Datum
ai_fdw_handler(PG_FUNCTION_ARGS)
{
	FdwRoutine *routine = makeNode(FdwRoutine);

	routine->GetForeignRelSize = aiGetForeignRelSize;
	routine->GetForeignPaths = aiGetForeignPaths;
	routine->GetForeignPlan = aiGetForeignPlan;
	routine->BeginForeignScan = aiBeginForeignScan;
	routine->IterateForeignScan = aiIterateForeignScan;
	routine->ReScanForeignScan = aiReScanForeignScan;
	routine->EndForeignScan = aiEndForeignScan;
	/* No modification, no parallel, no pushdown, no EXPLAIN ANALYZE hooks. */

	PG_RETURN_POINTER(routine);
}
