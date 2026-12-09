# Dicionário de dados — turismo_serra

Dicionário das tabelas silver e gold, conforme a §7.2 da
[Governança de Dados](https://github.com/labcidades-ufes/datalake/wiki/Governanca-de-Dados#72-dicionário-de-dados).
Na silver, todas as colunas de texto são gravadas em maiúsculas e em NFC.

Alterar nome, tipo ou significado de uma coluna é **ruptura de contrato** e exige aviso de
30 dias aos consumidores listados em `metadados.yml` ([G-14.1]).

Nenhuma coluna carrega dado pessoal: os arquivos da fonte não trazem CPF, CNPJ nem nome
de prestador ou tomador.

> **A completar:** as colunas originais da NFS-e passam da bronze para a silver com o nome
> da fonte. Listar aqui as que não estão abaixo, depois de conferir uma carga — §7.2.

---

## silver — `silver/turismo_serra/turismo_serra_<AAAAMMDD>.parquet`

Granularidade: uma linha por nota fiscal válida (`vlrservicos > 0`, a partir de jan/2024).
Sem chave: a fonte não fornece o número da NFS-e.

### Colunas da fonte tipadas

| Coluna | Tipo | Nulo | Domínio / unidade | Descrição |
| --- | --- | --- | --- | --- |
| `vlrservicos` | numérico | não | R$ | Valor dos serviços da nota. Sempre > 0. |
| `iss` | numérico | sim | R$ | ISS da nota. |
| `totalliquido` | numérico | sim | R$ | Valor líquido da nota. |
| `anoreferencia` | inteiro | não | ≥ 2024 | Ano de referência da nota. |
| `mesreferencia` | inteiro | não | 1 a 12 | Mês de referência da nota. |
| `dtprestacao` | data | sim | — | Data da prestação do serviço. |
| `prestadorbairro` | texto | sim | — | Bairro do prestador, como informado. |
| `prestadorcep` | texto | sim | — | CEP do prestador, como informado. |
| `prestacaoservico` | texto | sim | — | Município de prestação, como informado. |
| `tomadorcidade` | texto | sim | — | Município do tomador, como informado. |
| `tomadorestado` | texto | sim | — | UF do tomador, como informada. |
| `cnaeprestador` | texto | sim | — | CNAE informada na nota (formatação inconsistente). |
| `origem_arquivo` | texto | não | código CNAE | Nome do arquivo de origem, sem extensão. |

`descrcnae` é removida (encoding quebrado na fonte); usar `nome_cnae`.

### Colunas derivadas

| Coluna | Tipo | Nulo | Descrição |
| --- | --- | --- | --- |
| `bairro_padronizado` | texto | sim | Bairro do prestador após aliases e fuzzy match contra `base_bairros_brasil` (Serra/ES). Abaixo do limiar, o valor original normalizado. |
| `bairro_confianca_alta` | lógico | sim | Similaridade ≥ 0,85. |
| `bairro_similaridade` | numérico | sim | Similaridade Jaro-Winkler (0 a 1). |
| `cd_bairro`, `cd_municipio` | texto | sim | Códigos IBGE do bairro e do município, de `base_bairros_brasil`. |
| `cidade_prest_padronizada`, `municipio_prestacao` | texto | sim | Município de prestação padronizado contra `base_municipios_brasil`. Não comprova incidência do ISS. |
| `prest_confianca_alta` | lógico | sim | Similaridade do município de prestação ≥ 0,85. |
| `*_prest` | texto | sim | Atributos de `base_municipios_brasil` do município de prestação (`cod_ibge_7_prest`, `sigla_uf_prest`, regiões). |
| `cidade_tom_padronizada`, `municipio_tomador` | texto | sim | Município do tomador, casado por cidade + UF. |
| `uf_tomador` | texto | sim | Sigla da UF do tomador, normalizada. |
| `tom_confianca_alta`, `tom_similaridade` | lógico, numérico | sim | Confiança e similaridade do município do tomador. |
| `*_tom` | texto | sim | Atributos de `base_municipios_brasil` do município do tomador. |
| `cod_cnae_arquivo` | texto | não | CNAE do nome do arquivo, só dígitos. Referência adotada. |
| `cod_cnae_nota` | texto | sim | CNAE da nota, só dígitos. |
| `cnae_divergente` | lógico | não | `cod_cnae_nota` diferente de `cod_cnae_arquivo`. |
| `cod_cnae`, `nome_cnae`, `versao_cnae` | texto | sim | Subclasse oficial (ex.: `5611-2/02`), nome e versão, de `base_cnae`. |
| `cod_secao`, `cod_divisao`, `cod_grupo`, `cod_classe` | texto | sim | Hierarquia CNAE, de `base_cnae`. |

---

## gold — `turismo_serra_indicadores_mensais_<AAAAMMDD>.parquet`

Chave: `ano`, `mes`.

| Coluna | Tipo | Descrição |
| --- | --- | --- |
| `ano`, `mes` | inteiro | Período. |
| `data_referencia` | data | Primeiro dia do mês. |
| `faturamento_mensal` | numérico (R$) | Soma de `vlrservicos`. |
| `total_iss` | numérico (R$) | Soma de `iss`. |
| `qtd_operacoes` | inteiro | Número de notas. |
| `ticket_medio` | numérico (R$) | Média de `vlrservicos`. |
| `qtd_consumo_interno`, `qtd_consumo_externo` | inteiro | Notas por origem do consumo. |
| `indice_atividade` | numérico | Faturamento do mês ÷ faturamento do primeiro mês com valor > 0. |
| `variacao_sazonal` | numérico | Faturamento do mês ÷ média histórica − 1, sem ajuste de inflação. |
| `variacao_mom` | numérico | Faturamento do mês ÷ mês anterior − 1. |
| `mes_abrev`, `mes_nome` | fator | Rótulos para visualização. |

## gold — `turismo_serra_indicadores_cnae_<AAAAMMDD>.parquet`

Chave: `ano`, `mes`, `cod_cnae`. Só notas com CNAE identificada.

| Coluna | Tipo | Descrição |
| --- | --- | --- |
| `ano`, `mes` | inteiro | Período. |
| `cod_secao`, `cod_divisao`, `cod_cnae`, `nome_cnae`, `versao_cnae` | texto | CNAE, de `base_cnae`. |
| `faturamento` | numérico (R$) | Soma de `vlrservicos`. |
| `qtd_notas` | inteiro | Número de notas. |

## gold — `turismo_serra_indicadores_origem_<AAAAMMDD>.parquet`

Chave: `ano`, `mes`, `origem_cliente`. Só notas com origem identificada.

| Coluna | Tipo | Descrição |
| --- | --- | --- |
| `ano`, `mes` | inteiro | Período. |
| `origem_cliente` | texto | `CONSUMO INTERNO` ou `CONSUMO EXTERNO`. |
| `faturamento` | numérico (R$) | Soma de `vlrservicos`. |
| `qtd_notas` | inteiro | Número de notas. |

## gold — `turismo_serra_detalhe_<AAAAMMDD>.parquet`

Todas as colunas da silver, mais `origem_cliente` (`CONSUMO INTERNO` se o tomador é da Serra,
`CONSUMO EXTERNO` se é de outro município, nulo se o município do tomador não foi identificado;
regra aplicada na Gold sobre `municipio_tomador`), `ano`, `mes`, `indice_atividade`,
`variacao_sazonal`, `variacao_mom`, `mes_abrev` e `mes_nome` do mês da nota.
