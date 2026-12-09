#!/usr/bin/env Rscript

# Dominio: turismo_serra
# Descricao: exporta os indicadores da Gold em CSV e XLSX.
# Le a versao mais recente de cada tabela de gold/turismo_serra/ e grava, em
# dataviz/turismo_serra/, um CSV por tabela (separador ";", Latin1) e uma planilha
# unica com uma aba por tabela. Nao calcula nada: so reformata a Gold.
# A tabela "detalhe" (uma linha por nota fiscal) fica de fora de proposito: so os
# agregados sao exportados. Os arquivos herdam a classificacao INTERNA da base
# (acordo com a Prefeitura da Serra) e nao devem ser divulgados sem esse acordo.

library(openxlsx)
source("utils.R")

DOMINIO <- "turismo_serra"
PREFIXO_GOLD <- sprintf("gold/%s/", DOMINIO)
PREFIXO_SAIDA <- sprintf("dataviz/%s", DOMINIO)
ARQUIVO_XLSX <- "LabCidades - Dados turismo_serra.xlsx"
LIMITE_LINHAS_XLSX <- 1048575L

# tabela = TRUE se obrigatoria; FALSE se pode nao existir ainda
TABELAS <- list(
  indicadores_mensais = TRUE,
  indicadores_cnae = TRUE,
  indicadores_origem = TRUE
)

ler_gold <- function(tabela, obrigatoria) {
  padrao <- sprintf("%s_%s_[0-9]{8}[.]parquet$", DOMINIO, tabela)
  dados <- tryCatch(
    read_latest_parquet_from_minio(PREFIXO_GOLD, pattern = padrao),
    error = function(e) NULL
  )
  if (is.null(dados) || nrow(dados) == 0) {
    if (obrigatoria) stop(sprintf("Gold vazia ou ausente: %s%s_%s_AAAAMMDD.parquet", PREFIXO_GOLD, DOMINIO, tabela))
    cat("[EXPORTACAO] Tabela opcional ausente, ignorada:", tabela, "\n")
    return(NULL)
  }
  cat("[EXPORTACAO] Lida:", tabela, "| linhas:", nrow(dados), "\n")
  dados
}

enviar <- function(arquivo_local, destino) {
  if (!isTRUE(upload_file_to_minio(local_file = arquivo_local, path = destino))) {
    stop(sprintf("Falha ao enviar %s para o MinIO.", destino))
  }
  cat("[EXPORTACAO] Salvo:", destino, "\n")
}

exportar_csv <- function(dados, tabela) {
  nome <- sprintf("labcidades_%s_%s.csv", DOMINIO, tabela)
  local <- file.path(tempdir(), nome)
  on.exit(unlink(local), add = TRUE)
  write.csv2(dados, file = local, fileEncoding = "Latin1", row.names = FALSE, na = "")
  enviar(local, file.path(PREFIXO_SAIDA, "csv", nome))
}

exportacao <- function() {
  wb <- createWorkbook()
  for (tabela in names(TABELAS)) {
    dados <- ler_gold(tabela, TABELAS[[tabela]])
    if (is.null(dados)) next
    exportar_csv(dados, tabela)
    if (nrow(dados) > LIMITE_LINHAS_XLSX) {
      cat("[EXPORTACAO] Tabela acima do limite do Excel, fica so no CSV:", tabela, "\n")
      next
    }
    addWorksheet(wb, substr(tabela, 1, 31))
    writeData(wb, substr(tabela, 1, 31), dados)
  }
  if (length(names(wb)) == 0) stop("Nenhuma tabela exportada.")
  local <- file.path(tempdir(), ARQUIVO_XLSX)
  on.exit(unlink(local), add = TRUE)
  saveWorkbook(wb, local, overwrite = TRUE)
  enviar(local, file.path(PREFIXO_SAIDA, "xlsx", ARQUIVO_XLSX))
}

tryCatch({
  cat("============================================================\n")
  cat("[EXPORTACAO] Iniciando", DOMINIO, "\n")
  cat("============================================================\n")
  exportacao()
  cat("[EXPORTACAO] Finalizada com sucesso\n")
}, error = function(e) {
  cat("[EXPORTACAO] Erro fatal:", conditionMessage(e), "\n")
  quit(status = 1)
})
