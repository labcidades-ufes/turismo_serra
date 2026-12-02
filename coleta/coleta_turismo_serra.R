# ==============================================================================
# Script: coleta_turismo_serra.R (Bronze)
# Objetivo: Coletar todos os arquivos tabulares da pasta do Google Drive
#           (incluindo subpastas), consolidar e gravar na camada Bronze.
#
#           - Aceita .csv, .txt, .xlsx/.xls e planilhas nativas do Google.
#           - Detecta o encoding de cada CSV (UTF-8 x ISO-8859-1).
#           - Se o mesmo nome-base existir em mais de um formato (ex.:
#             "9329802.csv" e "9329802.xlsx"), mantém a versão com MAIS
#             registros; em empate, prefere .csv/.txt.
#           - Adiciona 'origem_arquivo' (nome do arquivo SEM extensão). O
#             pré-processamento usa essa coluna para inferir o CNAE do arquivo
#             (cod_cnae_arquivo) — mantenha o padrão de nomenclatura dos CSVs
#             originais da prefeitura (ex.: "5611-2-02.csv").
#
# Entrada:  Google Drive (pasta pública) — arquivos mensais de NFS-e
# Saída:    bronze/turismo_serra/turismo_serra_YYYYMMDD.parquet
# ==============================================================================

library(googledrive)
library(dplyr)
library(httr)
library(purrr)
library(stringr)
library(readr)
library(readxl)
source("utils.R")

Sys.setlocale("LC_ALL", "C.UTF-8")
drive_deauth()
set_config(add_headers(`User-Agent` = "Mozilla/5.0 (Windows NT 10.0; Win64; x64)"))

ID_PASTA <- "1IB6MeE8q9UlgGaABJ1sSBh4CRqQTY89p"

MIME_PASTA           <- "application/vnd.google-apps.folder"
MIME_PLANILHA_GOOGLE <- "application/vnd.google-apps.spreadsheet"
EXT_TABULAR          <- "(?i)\\.(csv|txt|xlsx?)$"

# Colunas que a Silver exige; arquivo sem elas interrompe a coleta.
COLUNAS_OBRIGATORIAS <- c(
  "vlrservicos", "iss", "totalliquido", "mesreferencia", "anoreferencia",
  "dtprestacao", "prestadorbairro", "prestacaoservico", "tomadorcidade",
  "tomadorestado", "cnaeprestador", "descrcnae", "prestadorcep"
)

# ------------------------------------------------------------------------------
# 1. Listagem dos arquivos no Google Drive (percorre subpastas do Drive)
# ------------------------------------------------------------------------------
#' Lista todos os itens de uma pasta do Drive, entrando nas subpastas.
#' n_max = Inf garante que toda a pasta seja listada, mesmo com muitos arquivos
#' (evita perda silenciosa de CNAEs/períodos por paginação incompleta).
listar_recursivo <- function(folder_id) {
  itens <- drive_ls(as_id(folder_id), n_max = Inf)
  if (nrow(itens) == 0) return(itens)

  itens$mime <- map_chr(itens$drive_resource, "mimeType", .default = NA_character_)
  eh_pasta   <- itens$mime %in% MIME_PASTA

  arquivos  <- itens[!eh_pasta, ]
  subpastas <- itens[eh_pasta, ]

  for (i in seq_len(nrow(subpastas))) {
    cat(sprintf("[BRONZE] Entrando na subpasta do Drive: %s\n", subpastas$name[i]))
    arquivos <- bind_rows(arquivos, listar_recursivo(subpastas$id[i]))
  }
  arquivos
}

listar_arquivos_drive <- function(folder_id) {
  cat("[BRONZE] Listando arquivos no Google Drive...\n")
  todos <- listar_recursivo(folder_id)
  if (nrow(todos) == 0) stop("[BRONZE] Nenhum arquivo encontrado na pasta do Drive.")

  todos <- tibble::tibble(
    id                 = todos$id,
    name               = todos$name,
    eh_planilha_google = todos$mime %in% MIME_PLANILHA_GOOGLE
  )

  suportado <- str_detect(todos$name, EXT_TABULAR) | todos$eh_planilha_google
  if (any(!suportado)) {
    cat(sprintf(
      "[BRONZE][AVISO] %d arquivo(s) em formato não suportado, ignorado(s): %s\n",
      sum(!suportado), paste(todos$name[!suportado], collapse = ", ")
    ))
  }

  arquivos <- todos[suportado, ]
  if (nrow(arquivos) == 0) stop("[BRONZE] Nenhum arquivo tabular encontrado na pasta.")
  cat(sprintf("[BRONZE] %d arquivo(s) tabular(es) encontrado(s) na pasta.\n", nrow(arquivos)))
  arquivos
}

# ------------------------------------------------------------------------------
# 2. Download com retry (a rede para o Google Drive apresenta falhas
#    intermitentes: timeouts/conexões resetadas)
# ------------------------------------------------------------------------------
baixar_com_retry <- function(item, destino, tentativas = 3) {
  for (tentativa in seq_len(tentativas)) {
    resultado <- tryCatch({
      if (item$eh_planilha_google) {
        # Planilha nativa do Google não tem link de download direto: exporta xlsx
        drive_download(as_id(item$id), path = destino, type = "xlsx",
                       overwrite = TRUE, verbose = FALSE)
      } else {
        url  <- sprintf("https://docs.google.com/uc?export=download&id=%s", item$id)
        resp <- GET(url, write_disk(destino, overwrite = TRUE), timeout(60))
        if (http_error(resp)) stop(sprintf("HTTP %s", status_code(resp)))
        # Cota excedida/página de aviso do Drive volta como HTML com status 200
        content_type <- headers(resp)[["content-type"]]
        if (!is.null(content_type) && grepl("text/html", content_type, ignore.case = TRUE)) {
          stop("O Google Drive retornou HTML em vez do arquivo")
        }
      }
      # Confere se o arquivo baixado tem conteúdo (download não truncou em 0 bytes)
      if (!file.exists(destino) || file.info(destino)$size == 0) stop("Arquivo baixado está vazio")
      TRUE
    }, error = function(e) {
      cat(sprintf("    [tentativa %d/%d] falhou: %s\n", tentativa, tentativas, conditionMessage(e)))
      FALSE
    })
    if (isTRUE(resultado)) return(invisible(TRUE))
    if (tentativa < tentativas) Sys.sleep(2 * tentativa)  # backoff progressivo
  }
  stop(sprintf("Download falhou após %d tentativas", tentativas))
}

# ------------------------------------------------------------------------------
# 3. Leitura robusta de arquivos tabulares
# ------------------------------------------------------------------------------
#' Lê um CSV detectando o encoding (UTF-8 x ISO-8859-1, mistura observada nos
#' arquivos da prefeitura). Tudo como character.
ler_csv_encoding_robusto <- function(filepath) {
  deteccao <- readr::guess_encoding(filepath, n_max = 5000)

  encoding_escolhido <- if (nrow(deteccao) > 0 && deteccao$confidence[1] >= 0.5) {
    deteccao$encoding[1]
  } else {
    "ISO-8859-1"
  }

  ler_com_delim <- function(delim) {
    readr::read_delim(
      filepath,
      delim = delim,
      locale = readr::locale(encoding = encoding_escolhido, decimal_mark = ","),
      col_types = readr::cols(.default = readr::col_character()),
      show_col_types = FALSE,
      trim_ws = TRUE
    )
  }

  tryCatch(ler_com_delim(";"), error = function(e) ler_com_delim(","))
}

#' Lê csv/txt/xlsx sempre devolvendo colunas character (permite bind_rows
#' consistente entre formatos diferentes).
ler_tabular_generico <- function(path) {
  if (grepl("\\.xlsx?$", path, ignore.case = TRUE)) {
    df <- readxl::read_excel(path, guess_max = 100000)
    df[] <- lapply(df, as.character)
    df
  } else {
    ler_csv_encoding_robusto(path)
  }
}

#' Nome do arquivo sem a extensão tabular (vira 'origem_arquivo').
nome_base <- function(nome) str_remove(nome, EXT_TABULAR)

#' Extensão local usada ao baixar (planilha nativa do Google vira .xlsx).
extensao_local <- function(item) {
  if (item$eh_planilha_google && !str_detect(item$name, EXT_TABULAR)) return(".xlsx")
  paste0(".", tolower(tools::file_ext(item$name)))
}

# ------------------------------------------------------------------------------
# 4. Coleta de um nome-base (1 arquivo, ou N formatos do mesmo arquivo)
# ------------------------------------------------------------------------------
ler_item_drive <- function(item, dir_tmp) {
  destino <- file.path(dir_tmp, paste0(item$id, extensao_local(item)))
  on.exit(unlink(destino), add = TRUE)
  baixar_com_retry(item, destino)
  df <- ler_tabular_generico(destino)

  colunas_ausentes <- setdiff(COLUNAS_OBRIGATORIAS, names(df))
  if (length(colunas_ausentes) > 0) {
    stop(sprintf("arquivo sem colunas obrigatórias: %s", paste(colunas_ausentes, collapse = ", ")))
  }
  if (nrow(df) == 0) stop("arquivo sem registros")
  df
}

#' Entre versões do mesmo nome-base, mantém a de MAIS registros; em empate,
#' prefere .csv/.txt (formato padrão da fonte).
resolver_duplicata <- function(dfs, nomes, base) {
  if (length(dfs) == 1) return(dfs[[1]])

  contagens <- map_int(dfs, nrow)
  cat(sprintf(
    "[BRONZE][AVISO] '%s' existe em %d formatos: %s\n",
    base, length(dfs),
    paste(sprintf("%s (%d registro(s))", nomes, contagens), collapse = " | ")
  ))

  candidatos <- which(contagens == max(contagens))
  if (length(candidatos) > 1) {
    preferidos <- candidatos[grepl("(?i)\\.(csv|txt)$", nomes[candidatos], perl = TRUE)]
    escolhido  <- if (length(preferidos) > 0) preferidos[1] else candidatos[1]
    cat(sprintf("[BRONZE]   Empate em %d registro(s) — mantendo '%s'.\n",
                max(contagens), nomes[escolhido]))
  } else {
    escolhido <- candidatos[1]
    cat(sprintf("[BRONZE]   '%s' tem mais registros (%d) — mantendo essa versão.\n",
                nomes[escolhido], max(contagens)))
  }
  dfs[[escolhido]]
}

# ------------------------------------------------------------------------------
# 5. Coleta completa
# ------------------------------------------------------------------------------
coletar <- function(folder_id) {
  arquivos <- listar_arquivos_drive(folder_id)
  bases    <- nome_base(arquivos$name)
  grupos   <- split(seq_len(nrow(arquivos)), factor(bases, levels = unique(bases)))

  dir_tmp <- tempfile("drive_")
  dir.create(dir_tmp)
  on.exit(unlink(dir_tmp, recursive = TRUE), add = TRUE)

  lista_dados <- vector("list", length(grupos))
  falhas      <- character(0)
  processados <- 0L

  for (g in seq_along(grupos)) {
    base <- names(grupos)[g]
    idx  <- grupos[[g]]

    dfs <- lapply(idx, function(i) {
      processados <<- processados + 1L
      cat(sprintf("  -> [%d/%d] %s\n", processados, nrow(arquivos), arquivos$name[i]))
      tryCatch(
        ler_item_drive(arquivos[i, ], dir_tmp),
        error = function(e) {
          cat(sprintf("[BRONZE][ERRO] Falha ao ler %s: %s\n", arquivos$name[i], conditionMessage(e)))
          falhas <<- c(falhas, arquivos$name[i])
          NULL
        }
      )
    })
    if (any(map_lgl(dfs, is.null))) next

    df <- resolver_duplicata(dfs, arquivos$name[idx], base)
    df$origem_arquivo <- base
    lista_dados[[g]] <- df
  }

  # Não seguimos silenciosamente: se algum arquivo falhou, a coleta fica
  # incompleta (faltaria CNAE/período) — melhor parar e investigar.
  if (length(falhas) > 0) {
    stop(sprintf(
      "Falha ao coletar %d de %d arquivo(s): %s",
      length(falhas), nrow(arquivos), paste(falhas, collapse = ", ")
    ))
  }

  n_colunas <- unique(map_int(lista_dados, ncol))
  if (length(n_colunas) > 1) {
    cat("[BRONZE][AVISO] Nem todos os arquivos têm o mesmo conjunto de colunas — colunas ausentes serão preenchidas com NA.\n")
  }

  dados <- bind_rows(lista_dados)
  cat(sprintf("[BRONZE] %d registros coletados de %d nome(s) de arquivo (100%% da pasta).\n",
              nrow(dados), length(grupos)))
  dados
}

# ------------------------------------------------------------------------------
# 6. Gravação na camada Bronze
# ------------------------------------------------------------------------------
salvar_bronze <- function(data) {
  filepath <- sprintf("bronze/turismo_serra/turismo_serra_%s.parquet", format(Sys.time(), "%Y%m%d"))
  cat(sprintf("[BRONZE] Salvando em: %s\n", filepath))
  write_parquet_to_minio(data, filepath)
  filepath
}

# ------------------------------------------------------------------------------
# 7. Execução
# ------------------------------------------------------------------------------
tryCatch({
  message("--- INICIANDO COLETA TURISMO SERRA ---")
  dados_brutos <- coletar(ID_PASTA)
  saida        <- salvar_bronze(dados_brutos)
  cat(sprintf("[BRONZE] Concluído: %s | %d registros\n", saida, nrow(dados_brutos)))
}, error = function(e) {
  cat("[BRONZE] Erro crítico:", conditionMessage(e), "\n")
  quit(status = 1)
})
