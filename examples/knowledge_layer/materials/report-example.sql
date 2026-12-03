SELECT service_type_id, count(*) FROM service.service_event WHERE status = 'completed' GROUP BY service_type_id;
