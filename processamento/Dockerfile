# Base do R (dags/utils/r_duckdb). O Makefile sobrescreve via --build-arg.
ARG BASE_IMAGE=utils-r_duckdb:4.6.1-1
FROM ${BASE_IMAGE}

# duckdb, DBI e aws.s3 já vêm na imagem base (utils.R); aqui só o dplyr.
RUN R -q -e "pkgs <- c('dplyr'); \
             install.packages(pkgs); \
             stopifnot(all(pkgs %in% rownames(installed.packages())))"

WORKDIR /app

COPY dags/turismo_serra/processamento/processamento_turismo_serra.R .

CMD ["Rscript", "processamento_turismo_serra.R"]
