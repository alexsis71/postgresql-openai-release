\set ON_ERROR_STOP on

INSERT INTO ai.model_profile (profile,endpoint,model,knowledge_text,request_options)
VALUES ('knowledge_demo', :'model_endpoint', :'model_id', true,
        '{"temperature":0,"chat_template_kwargs":{"enable_thinking":false}}');
