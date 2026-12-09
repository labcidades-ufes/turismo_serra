# Testes da Gold de turismo_serra (sem MinIO): classificacao da origem do consumo e
# indicadores. Imagem do processamento (dplyr):
#
#   docker run --rm -w /app -v "<pasta tests>:/testes" turismo_serra-processamento:latest \
#     Rscript /testes/test_gold.R
expressoes <- parse("/app/processamento_turismo_serra.R")
for (e in expressoes[-length(expressoes)]) eval(e, envir = globalenv())
ok <- function(cond, msg) if (!isTRUE(cond)) stop("FALHOU: ", msg, call. = FALSE)
cat("--- testes da Gold de turismo_serra ---\n")

silver <- data.frame(
  anoreferencia = 2024L, mesreferencia = 1L,
  vlrservicos = c(100, 50, 10, 40), iss = c(5, 2.5, 0.5, 2),
  municipio_tomador = c("SERRA", "VITORIA", NA, " serra "),
  cod_secao = "I", cod_divisao = "56", cod_cnae = "5611-2/02", nome_cnae = "RESTAURANTES", versao_cnae = "2.3",
  stringsAsFactors = FALSE)

c1 <- classificar_origem(silver)
ok(identical(c1$origem_cliente, c("CONSUMO INTERNO", "CONSUMO EXTERNO", NA, "CONSUMO INTERNO")),
   "interno = tomador na Serra (ignora caixa e espacos); externo = outro municipio; nulo = sem municipio")
ok(identical(classificar_origem(data.frame(municipio_tomador = ""))$origem_cliente, NA_character_), "municipio vazio fica nulo")

m <- calcular_indicadores_mensais(c1)
ok(nrow(m) == 1L && m$faturamento_mensal == 200 && m$qtd_operacoes == 4L, "faturamento e operacoes do mes")
ok(m$qtd_consumo_interno == 2L && m$qtd_consumo_externo == 1L, "contagem de interno e externo")

o <- calcular_indicadores_origem(c1)
ok(nrow(o) == 2L && o$faturamento[o$origem_cliente == "CONSUMO INTERNO"] == 140 &&
   o$faturamento[o$origem_cliente == "CONSUMO EXTERNO"] == 50, "indicadores por origem (sem notas de origem nula)")

cat("TESTES_GOLD_TURISMO_OK\n")
