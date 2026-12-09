# Testes das funcoes da Silver de turismo_serra (sem MinIO).
# Avalia o script real, menos a execucao final, entao precisa da imagem do
# pre_processamento (dplyr, stringr, stringi, stringdist, lubridate).
#
#   docker run --rm -w /app -v "<pasta tests>:/testes" turismo_serra-pre_processamento:latest \
#     Rscript /testes/test_silver.R
expressoes <- parse("/app/pre_processamento_turismo_serra.R")
for (e in expressoes[-length(expressoes)]) eval(e, envir = globalenv())
ok <- function(cond, msg) if (!isTRUE(cond)) stop("FALHOU: ", msg, call. = FALSE)
cat("--- testes da Silver de turismo_serra ---\n")

# Utilitarios
ok(identical(normalizar_cod_cnae("5611-2/02"), "5611202"), "normalizar_cod_cnae remove separadores")
ok(identical(normalizar_uf(c("Espírito Santo", "es", "Atlantida")), c("ES", "ES", NA_character_)), "normalizar_uf")
ok(isTRUE(all.equal(corrigir_valores(c("62.000,00", "437.5", "R$ 1.234,50")), c(62000, 437.5, 1234.5))),
   "corrigir_valores aceita formato BR e US")
ok(aplicar_alias_bairro("CENTRO", "29176970") == "SERRA CENTRO", "CENTRO com o CEP da Serra")
ok(aplicar_alias_bairro("CENTRO", "29170000") == "CENTRO", "CENTRO com outro CEP continua CENTRO")
ok(aplicar_alias_bairro("TIMS", "1") == "TERMINAL INTERMODAL DA SERRA", "alias TIMS")
ok(aplicar_alias_bairro("MANGUINHOS", NA) == "MANGUINHOS", "bairro sem alias e CEP ausente")

# validar_colunas_bronze
bronze_min <- as.data.frame(setNames(replicate(14, character(1), simplify = FALSE),
  c("vlrservicos", "iss", "totalliquido", "mesreferencia", "anoreferencia", "dtprestacao",
    "prestadorbairro", "prestacaoservico", "tomadorcidade", "tomadorestado", "cnaeprestador",
    "descrcnae", "origem_arquivo", "prestadorcep")))
validar_colunas_bronze(bronze_min)
erro <- tryCatch({ validar_colunas_bronze(bronze_min[, -1]); NULL }, error = identity)
ok(inherits(erro, "error") && grepl("vlrservicos", conditionMessage(erro)), "coluna obrigatoria ausente falha")

# filtrar_periodo_e_valor: valor invalido/zero e anos anteriores a 2024 saem
d <- data.frame(vlrservicos = c(100, 0, NA, 50, 70, 80), anoreferencia = c(2024L, 2024L, 2024L, 2023L, NA, 2025L),
                mesreferencia = c(1L, 1L, 1L, 1L, 1L, 2L), dtprestacao = as.Date("2024-01-10"))
f <- filtrar_periodo_e_valor(d)
ok(nrow(f) == 2L && all(f$vlrservicos %in% c(100, 80)), "filtro de valor e periodo")

# remover_nota_descartada: as duas ocorrencias saem, o resto fica
n <- data.frame(vlrservicos = c(VALOR_NOTA_DESCARTADA, VALOR_NOTA_DESCARTADA, 10, VALOR_NOTA_DESCARTADA),
                dtprestacao = c(DATA_NOTA_DESCARTADA, DATA_NOTA_DESCARTADA, DATA_NOTA_DESCARTADA, NA),
                anoreferencia = 2024L, mesreferencia = 11L)
r <- remover_nota_descartada(n)
ok(nrow(r) == 2L, "remove so a nota descartada (e nao confunde data ausente)")

# criar_chaves: a CNAE do arquivo manda; divergencia da nota e sinalizada
k <- criar_chaves(data.frame(
  prestadorbairro = c("Centro", "Jardim Limoeiro"), prestadorcep = c("29176-970", "29164-000"),
  tomadorcidade = c("Serra", "Vitória"), tomadorestado = c("ES", "Espírito Santo"),
  origem_arquivo = c("5611202.csv", "5611202.csv"), cnaeprestador = c("5611-2/02", "5611-02-02"),
  stringsAsFactors = FALSE))
ok(identical(k$key_cnae, c("5611202", "5611202")), "key_cnae vem do nome do arquivo")
ok(identical(k$cnae_divergente, c(FALSE, TRUE)), "divergencia entre CNAE da nota e do arquivo")
ok(identical(k$key_bairro[1], "SERRA CENTRO") && identical(k$key_uf_tom, c("ES", "ES")), "chaves de bairro e UF")

# padronizar_tomador: copia municipio e UF padronizados; nao classifica mais a origem
t <- padronizar_tomador(data.frame(cidade_tom_padronizada = c("SERRA", NA), key_uf_tom = c("ES", NA),
                                   stringsAsFactors = FALSE))
ok(identical(t$municipio_tomador, c("SERRA", NA)) && identical(t$uf_tomador, c("ES", NA)), "padronizar_tomador")
ok(!("origem_cliente" %in% names(t)), "a Silver nao classifica a origem (isso e da Gold)")

# avaliar_qualidade_silver
s <- data.frame(nome_cnae = c("A", "B", NA, "D"), municipio_tomador = c("SERRA", "", NA, "VITORIA"), stringsAsFactors = FALSE)
q <- avaliar_qualidade_silver(s, n_anterior = 4L)
ok(q$valor[q$verificacao == "sem_cnae"] == 0.25 && !q$ok[q$verificacao == "sem_cnae"], "CNAE acima do limite reprova")
ok(q$valor[q$verificacao == "sem_municipio_tomador"] == 0.5 && q$ok[q$verificacao == "sem_municipio_tomador"], "tomador e informativo")
ok(q$ok[q$verificacao == "queda_vs_silver_anterior"] && q$ok[q$verificacao == "registros"], "sem queda e com registros passa")
q2 <- avaliar_qualidade_silver(data.frame(nome_cnae = "A", municipio_tomador = "SERRA"), n_anterior = 100L)
ok(!q2$ok[q2$verificacao == "queda_vs_silver_anterior"], "queda de 99% em relacao a Silver anterior reprova")
q3 <- avaliar_qualidade_silver(s)
ok(is.na(q3$valor[q3$verificacao == "queda_vs_silver_anterior"]) && q3$ok[q3$verificacao == "queda_vs_silver_anterior"],
   "sem Silver anterior nao reprova")
ok(!avaliar_qualidade_silver(s[0, ])$ok[1], "Silver vazia reprova")

cat("TESTES_SILVER_TURISMO_OK\n")
