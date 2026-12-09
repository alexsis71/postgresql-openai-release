MODULE_big = ai_fdw
OBJS = ai_fdw.o http.o
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
PG_CPPFLAGS += $(shell curl-config --cflags)
SHLIB_LINK += $(shell curl-config --libs)
include $(PGXS)
