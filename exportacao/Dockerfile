# Base do R (dags/utils/r_duckdb). O Makefile sobrescreve via --build-arg.
ARG BASE_IMAGE=utils-r_duckdb:4.6.1-1
FROM ${BASE_IMAGE}

RUN R -q -e "pkgs <- c('openxlsx'); \
             install.packages(pkgs); \
             stopifnot(all(pkgs %in% rownames(installed.packages())))"

WORKDIR /app
COPY dags/turismo_serra/exportacao/ .

CMD ["Rscript", "--vanilla", "exportacao.R"]
