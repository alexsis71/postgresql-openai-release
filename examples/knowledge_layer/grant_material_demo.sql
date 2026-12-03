\set ON_ERROR_STOP on
GRANT EXECUTE ON FUNCTION ai.reprocess_artifact(uuid,integer,text),ai.reprocess_artifact_text(uuid,integer,text),
    ai.bind_artifact_text(uuid,text,text),ai.artifact_status(uuid),ai.artifact_status_text(uuid),
    ai.import_artifact(text,text,bytea,text,text,boolean,boolean),
    ai.import_artifact_text(text,text,bytea,text,text,boolean,boolean) TO knowledge_author;
GRANT EXECUTE ON FUNCTION ai.artifact_status(uuid),ai.artifact_status_text(uuid) TO knowledge_reader;
