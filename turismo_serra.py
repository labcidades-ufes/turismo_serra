from datetime import datetime, timedelta
from airflow import DAG
from airflow.providers.docker.operators.docker import DockerOperator
import os

# Curador nominal no owner — [G-4.1]. Manter igual ao campo `curador` do metadados.yml.
default_args = {
    "owner": "Maycon Ricardo Carneiro Brendler",
    "depends_on_past": False,
    "start_date": datetime(2024, 1, 1),
    "email_on_failure": False,  # obrigatório True + "email" ao entrar em produção — [G-13.1]
    "email_on_retry": False,
    "retries": 1,
    "retry_delay": timedelta(minutes=5),
}

docker_network = os.getenv("DOCKER_NETWORK")


def docker_task(task_id, image, environment=None):
    return DockerOperator(
        task_id=task_id,
        image=image,
        api_version="auto",
        auto_remove="success",
        docker_url="unix://var/run/docker.sock",
        network_mode=docker_network,
        mount_tmp_dir=False,
        environment=environment or {},
    )


with DAG(
    dag_id="turismo_serra",
    schedule="@weekly",  # arquivos mensais chegam ao Drive em data variável; igual a periodicidade.coleta da ficha
    catchup=False,
    default_args=default_args,
    tags=["turismo", "serra", "iss"],
) as dag:
    # Bronze: arquivos de NFS-e do Google Drive → MinIO
    coleta            = docker_task("coleta_turismo_serra", "turismo_serra-coleta:latest")
    # Silver: limpeza, tipagem e enriquecimento com bairros, municípios e CNAE
    pre_processamento = docker_task(
        "pre_processamento_turismo_serra",
        "turismo_serra-pre_processamento:latest",
        # Trava de qualidade da Silver: "true" faz a execucao falhar se uma verificacao
        # (cobertura do CNAE, queda de registros) sair do limite; "false" so registra o alerta.
        environment={"SILVER_EXIGIR_QUALIDADE": os.getenv("TURISMO_SERRA_EXIGIR_QUALIDADE", "false")},
    )
    # Gold: indicadores econômicos
    processamento     = docker_task("processamento_turismo_serra", "turismo_serra-processamento:latest")
    # Reformata os indicadores da Gold (CSV e XLSX em dataviz/turismo_serra/); nao calcula nada.
    exportacao        = docker_task("exportacao_turismo_serra", "turismo_serra-exportacao:latest")

    coleta >> pre_processamento >> processamento >> exportacao
