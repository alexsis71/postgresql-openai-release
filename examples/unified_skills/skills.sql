\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS draft_author;

SELECT ai.publish_skill($skill$
{
  "name": "material-receipts",
  "description": "Verified Synthetic Lab metric warehouse_receipts",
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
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
        "source": "synthetic_lab/schema/01_material.sql"
      }
    ],
    "attributes": {
      "null_input": "STRICT",
      "volatility": "STABLE",
      "security": "INVOKER"
    }
  },
  "verification": {
    "package": "material-receipts",
    "sha256": "48236de3fbcfbcaeb8765cbbdbe430c75f699a8a26d2147255f497017acf677f"
  }
}
$skill$::jsonb, 1);

INSERT INTO ai.skill_binding(target_schema,target_function,skill_name,skill_version) VALUES ('draft_author','warehouse_receipts','material-receipts',1);

SELECT ai.publish_skill($skill$
{
  "name": "service-revenue",
  "description": "Verified Synthetic Lab metric type_revenue",
  "instructions": "Apply the formal facts and declared grain. Keep domain relations qualified. Use STRICT for functions and invoker rights. Return one numeric. Arguments, in order, are the entity identifier, period start and end.",
  "catalog_objects": [
    "service.service_event"
  ],
  "sql_examples": [],
  "requires_snapshot": true,
  "unified": {
    "domain": "service",
    "scope": "type_revenue",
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
      "return_type",
      "source",
      "status",
      "unit"
    ],
    "anchors": [
      "посчитай выручку от оказанных услуг по виду за период",
      "какая выручка от оказанных услуг этого вида за период"
    ],
    "clauses": {
      "включая отменённые услуги": {
        "status": "completed_or_cancelled"
      }
    },
    "facts": [
      {
        "id": "type_revenue.source",
        "decision": "source",
        "value": "service.service_event",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.entity",
        "decision": "entity",
        "value": "service_type_id",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.measure",
        "decision": "measure",
        "value": "amount",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.aggregate",
        "decision": "aggregate",
        "value": "sum",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.status",
        "decision": "status",
        "value": "completed",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.unit",
        "decision": "unit",
        "value": "currency",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.join",
        "decision": "join",
        "value": "none",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.date",
        "decision": "date",
        "value": "occurred_at",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.bounds",
        "decision": "bounds",
        "value": "[)",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.empty",
        "decision": "empty",
        "value": "zero",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.null",
        "decision": "null",
        "value": "strict",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.argument_types",
        "decision": "argument_types",
        "value": [
          "integer",
          "timestamp without time zone",
          "timestamp without time zone"
        ],
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "type_revenue.return_type",
        "decision": "return_type",
        "value": "numeric",
        "scope": {
          "domain": "service",
          "scope": "type_revenue"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      }
    ],
    "attributes": {
      "null_input": "STRICT",
      "volatility": "STABLE",
      "security": "INVOKER"
    }
  },
  "verification": {
    "package": "service-revenue",
    "sha256": "a75f2acbdfeb3e2c18538af2c5922be0425b2776a2995968b55d1ace4a3a1971"
  }
}
$skill$::jsonb, 1);

INSERT INTO ai.skill_binding(target_schema,target_function,skill_name,skill_version) VALUES ('draft_author','type_revenue','service-revenue',1);

SELECT ai.publish_skill($skill$
{
  "name": "service-completed-view",
  "description": "Verified Synthetic Lab metric completed_by_type",
  "instructions": "Apply the formal facts and declared grain. Keep domain relations qualified. Use STRICT for functions and invoker rights. Return ordered columns service_type_id integer and completed_events bigint.",
  "catalog_objects": [
    "service.service_event"
  ],
  "sql_examples": [],
  "requires_snapshot": true,
  "unified": {
    "domain": "service",
    "scope": "completed_by_type",
    "object_kind": "view",
    "required": [
      "aggregate",
      "entity",
      "join",
      "measure",
      "source",
      "status",
      "unit"
    ],
    "anchors": [
      "покажи число завершённых услуг по видам"
    ],
    "clauses": {
      "включая отменённые услуги": {
        "status": "completed_or_cancelled"
      }
    },
    "facts": [
      {
        "id": "completed_by_type.source",
        "decision": "source",
        "value": "service.service_event",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "completed_by_type.entity",
        "decision": "entity",
        "value": "service_type_id",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "completed_by_type.measure",
        "decision": "measure",
        "value": "*",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "completed_by_type.aggregate",
        "decision": "aggregate",
        "value": "count",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "completed_by_type.status",
        "decision": "status",
        "value": "completed",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "completed_by_type.unit",
        "decision": "unit",
        "value": "events",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      },
      {
        "id": "completed_by_type.join",
        "decision": "join",
        "value": "none",
        "scope": {
          "domain": "service",
          "scope": "completed_by_type"
        },
        "version": 1,
        "status": "confirmed",
        "source": "synthetic_lab/schema/02_service.sql"
      }
    ],
    "attributes": {}
  },
  "verification": {
    "package": "service-completed-view",
    "sha256": "8b618c5e5a3c65b9224cdd420c7369f2d37203f29df57c0eb72fe9878f87e1ef"
  }
}
$skill$::jsonb, 1);

INSERT INTO ai.skill_binding(target_schema,target_function,skill_name,skill_version) VALUES ('draft_author','completed_by_type','service-completed-view',1);

COMMIT;
