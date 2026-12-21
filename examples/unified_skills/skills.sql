\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS draft_author;

SELECT ai.publish_skill($skill$
{
  "name": "material-receipts",
  "description": "Posted warehouse receipts in kilograms",
  "instructions": "Apply the formal facts and declared grain. Keep domain relations qualified. Use STRICT for functions and invoker rights. Return one numeric. Arguments, in order, are the entity identifier, period start and end.",
  "catalog_objects": [
    "material.operation"
  ],
  "sql_examples": [],
  "requires_snapshot": true,
  "unified": {
    "domain": "material",
    "scope": "warehouse_receipts",
    "object_kind": "function",
    "required": [
      "aggregate",
      "argument_types",
      "bounds",
      "date",
      "empty",
      "entity",
      "join",
      "measure",
      "null",
      "operation",
      "return_type",
      "source",
      "status",
      "unit"
    ],
    "anchors": [
      "посчитай официальные поступления по складу за период",
      "сколько материала официально поступило на склад за период"
    ],
    "clauses": {
      "включая черновики": {
        "status": "all"
      }
    },
    "facts": [
      {
        "id": "warehouse_receipts.source",
        "decision": "source",
        "value": "material.operation",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.entity",
        "decision": "entity",
        "value": "warehouse_id",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.measure",
        "decision": "measure",
        "value": "quantity",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.aggregate",
        "decision": "aggregate",
        "value": "sum",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.status",
        "decision": "status",
        "value": "posted",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.unit",
        "decision": "unit",
        "value": "kg",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.join",
        "decision": "join",
        "value": "none",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.date",
        "decision": "date",
        "value": "operation_date",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.bounds",
        "decision": "bounds",
        "value": "[)",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.empty",
        "decision": "empty",
        "value": "zero",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.null",
        "decision": "null",
        "value": "strict",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.argument_types",
        "decision": "argument_types",
        "value": [
          "integer",
          "date",
          "date"
        ],
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.return_type",
        "decision": "return_type",
        "value": "numeric",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      },
      {
        "id": "warehouse_receipts.operation",
        "decision": "operation",
        "value": "receipt",
        "scope": {
          "domain": "material",
          "scope": "warehouse_receipts"
        },
        "version": 1,
        "status": "confirmed",
        "source": "examples/release/warehouse.sql"
      }
    ],
    "attributes": {
      "null_input": "STRICT",
      "volatility": "STABLE",
      "security": "INVOKER"
    }
  }
}
$skill$::jsonb, 1);

INSERT INTO ai.skill_binding(target_schema,target_function,skill_name,skill_version) VALUES ('draft_author','warehouse_receipts','material-receipts',1);

COMMIT;
