# Turismo Serra

Pipeline de dados que apura indicadores econômicos do setor de turismo do município da Serra/ES a partir das notas fiscais de serviço (NFS-e/ISS) da prefeitura.

Submódulo do [Data Lake do Lab Cidades UFES](https://github.com/labcidades-ufes/datalake), montado em `dags/turismo_serra/`. Instalação, build e convenções estão na [Wiki do Data Lake](https://github.com/labcidades-ufes/datalake/wiki).

| | |
| --- | --- |
| **Ficha da base** | [`metadados.yml`](metadados.yml): curador, estado, classificação, regras de qualidade, dependências e limitações |
| **Dicionário de dados** | [`docs/dicionario.md`](docs/dicionario.md) |
| **DAG** | `turismo_serra` (semanal) |
| **Estado** | homologação |
| **Classificação** | interna (todas as camadas), até acordo de abertura com a Prefeitura |

## Estrutura do projeto

- `coleta/`: baixa os arquivos mensais de NFS-e (CSV, TXT, XLSX ou planilha Google, incluindo subpastas) de uma pasta pública do Google Drive, detecta o encoding, descarta a versão de menor volume quando o mesmo arquivo existe em mais de um formato e salva na camada bronze.
- `pre_processamento/`: limpa, tipa e enriquece os dados da bronze (via fuzzy matching contra as bases gold `base_bairros_brasil`, `base_municipios_brasil` e `base_cnae`) para a camada silver.
- `processamento/`: agrega a silver e calcula os indicadores econômicos para a camada gold.
- `exportacao/`: etapa opcional que reformata os três indicadores da Gold em CSV e XLSX, em `dataviz/turismo_serra/`. Não exporta o `detalhe` (nota a nota) e herda a classificação interna da base.
- `turismo_serra.py`: DAG do Airflow que encadeia as etapas (`coleta -> pre_processamento -> processamento -> exportacao`).

## Fluxo do pipeline

1. Coleta: Google Drive (CSVs de NFS-e) -> `bronze/turismo_serra/`
2. Pré-processamento: `bronze/turismo_serra/` + gold de referência (`base_bairros_brasil`, `base_municipios_brasil`, `base_cnae`) -> `silver/turismo_serra/`
3. Processamento: `silver/turismo_serra/` -> `gold/turismo_serra/`
4. Exportação (opcional): `gold/turismo_serra/` (indicadores) -> `dataviz/turismo_serra/csv/` e `dataviz/turismo_serra/xlsx/`

## Convenção de camadas

- Bronze: arquivos de NFS-e como extraídos do Google Drive, sem tratamento, com a coluna `origem_arquivo` (nome do arquivo sem extensão).
- Silver: dados tipados, filtrados (a partir de jan/2024) e enriquecidos com bairro, município (prestação e tomador) e CNAE padronizados. A nota de R$ 12.793.282.740,00 de 06/11/2024 (duas ocorrências, em arquivos de CNAE diferentes) é descartada conforme regra de limpeza aprovada. Variações de grafia de bairro são resolvidas por aliases antes do match com `gold/base_bairros_brasil` (`DE FATIMA`, `DAS LARANJEIRAS`, `P.RES.LARANJEIRAS`, `TIMS` -> `TERMINAL INTERMODAL DA SERRA`), e `CENTRO` com CEP 29176970 vira `SERRA CENTRO`. A Silver não classifica a origem do consumo: grava `municipio_tomador` e `uf_tomador`, e a classificação é regra de negócio da Gold. Antes de gravar, a Silver confere volume, cobertura do CNAE e queda de registros em relação à Silver anterior (ver `qualidade` na ficha).
- Gold: indicadores consolidados para consumo:
  - `turismo_serra_indicadores_mensais_*.parquet`: faturamento, ISS, ticket médio e sazonalidade por mês.
  - `turismo_serra_indicadores_cnae_*.parquet`: faturamento por CNAE (seção/subclasse) por mês.
  - `turismo_serra_indicadores_origem_*.parquet`: faturamento por origem do consumo (interno vs. externo). A Gold deriva `origem_cliente` de `municipio_tomador`: tomador na Serra é consumo interno; em outro município, externo; sem município, nulo.
  - `turismo_serra_detalhe_*.parquet`: silver enriquecida com os indicadores mensais.

## Requisitos operacionais

- As bases Gold `base_bairros_brasil`, `base_municipios_brasil` e `base_cnae` devem existir antes da execução da etapa Silver.
- A coleta e a Silver exigem as colunas de NFS-e usadas no tratamento (incluindo `prestadorcep`); arquivo sem elas interrompe o pipeline.
- A variação sazonal é o desvio do faturamento mensal em relação à média histórica da série, sem ajuste de inflação.

## Testes

Sem MinIO, nas imagens já construídas (a pasta `tests/` é montada, não faz parte das imagens):

```
docker run --rm -w /app -v "<pasta>/turismo_serra/tests:/testes" turismo_serra-pre_processamento:latest Rscript /testes/test_silver.R
docker run --rm -w /app -v "<pasta>/turismo_serra/tests:/testes" turismo_serra-processamento:latest Rscript /testes/test_gold.R
```

Esperado: `TESTES_SILVER_TURISMO_OK` e `TESTES_GOLD_TURISMO_OK`.
