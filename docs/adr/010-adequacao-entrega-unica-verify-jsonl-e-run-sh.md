# ADR 010: Adequação à Entrega Única, Operação `VERIFY` no JSONL e Contrato `run.sh`

- **Status:** Aceito
- **Data:** 2026-12-04
- **Relacionado a:** [ADR 006](006-protocolo-json-lines.md), [ADR 007](007-interface-de-linha-de-comando.md)

---

## 1. Contexto e Problema

Durante o andamento do semestre, o escopo oficial do trabalho foi reformulado pela disciplina, substituindo o plano original em três etapas (com avaliação em Docker) por uma especificação condensada de entrega única:

1. **Escopo em entrega única:** o foco passou a ser correção funcional e persistência entre reinicializações para as operações `PUT`, `GET`, `DELETE` e `VERIFY` sobre chaves `uint64` e valores UTF-8 de tamanho variável, sem exigir os recursos das antigas Etapas 2 e 3 (`SCAN`, MemTable/SSTables, múltiplos índices, compressão, Bloom Filter, cache de blocos, adaptação dinâmica ou recuperação pós-crash como requisito mandatório). A base WAL + índice Bitcask com CRC32, `fsync` e truncamento pós-crash documentada nos ADRs 001–009 foi mantida por atender integralmente aos requisitos com margem adicional de integridade.
2. **Operação `VERIFY` no protocolo JSONL:** `VERIFY` passou a ser exigido diretamente no fluxo JSONL (`{"id": N, "op": "verify"}` -> `{"id": N, "status": "ok"}` ou `{"id": N, "status": "error", "message": "..."}`), além do subcomando de CLI. Cada linha de entrada deve produzir exatamente uma resposta JSON preservando o `id`, com igualdade exata de objeto JSON (sem campos extras em respostas `ok`) e resposta explícita `status: "error"` em falhas.
3. **Novo contrato de execução, validação e entrega:** o uso de Docker foi removido; a avaliação automatizada em Linux passou a exigir um script `./run.sh --data-dir CAMINHO --input CAMINHO --output CAMINHO` na raiz, capaz de criar `--data-dir` quando necessário e preservar o estado entre processos consecutivos (validado por dois workloads públicos em sequência: `setup` seguido de `restart` sobre o mesmo diretório). A entrega passou a ser um arquivo `.zip` contendo na raiz `README.md`, `run.sh`, código-fonte, testes do grupo e relatório técnico (`report.pdf`, de 2 a 4 páginas), sem binários temporários ou artefatos de build.

---

## 2. Decisão

1. **Adição de `Operation::Verify` em `src/protocol.rs`:**
   - Adicionada a variante unitária `Operation::Verify` ao enum `Operation` (internamente tagueado por `#[serde(tag = "op", rename_all = "snake_case")]`) e o construtor auxiliar `Request::verify(id)`.
   - Em `execute_request`, `Operation::Verify` invoca `engine.verify()`, retornando `Response::ok(req_id)` (`{"id":N,"status":"ok"}`) quando íntegro ou `Response::error(req_id, err.to_string())` em caso de corrupção/falha de I/O.
   - Atualizado `DescribeReport` em `src/cli.rs` para incluir `"verify"` em `supported_operations`.

2. **Criação do wrapper `run.sh` na raiz do repositório:**
   - Recebe diretamente `--data-dir`, `--input` e `--output` e os encaminha para `target/release/engine run "$@"`, preservando o diretório de trabalho corrente do chamador para que caminhos relativos continuem válidos.
   - Compila automaticamente via `cargo build --release --manifest-path "$SCRIPT_DIR/Cargo.toml" --quiet` apenas quando o binário não existe ou quando `Cargo.toml`/`src/` possuem arquivos mais recentes que o binário.

3. **Documentação oficial na raiz (`README.md`) e ampliação de testes (`tests/jsonl_workload_e2e_test.rs`):**
   - Criado `README.md` na raiz cobrindo integrantes, pré-requisitos, comandos de execução e validação pública, testes, arquitetura, formato físico de `data.wal` e limitações conhecidas.
   - Adicionados testes de integração cobrindo o fluxo sequencial de persistência com `verify` e reinserção, valores de tamanhos extremos/UTF-8 e detecção de corrupção em `verify` via JSONL.

---

## 3. Justificativa e Alternativas Consideradas

- **Reaproveitamento de `engine.verify()` em vez de lógica paralela:** garante que a auditoria de integridade via JSONL e via subcomando `engine verify` executem exatamente o mesmo fluxo de flush + varredura linear com validação de CRC32 (`WalReader::verify_file`).
- **Wrapper `run.sh` compilando sob demanda vs. enviar binário pré-compilado no `.zip`:** as regras de entrega proíbem enviar binários temporários ou artefatos gerados (`target/`) no `.zip` e autorizam compilação dentro do `run.sh` desde que documentada no `README.md`. Checar timestamps antes de acionar `cargo build --release` evita recompilações desnecessárias em execuções consecutivas (como o par `setup` -> `restart`).
- **Manutenção de `Operation::Scan` retornando erro explícito:** preserva compatibilidade com testes existentes e cumpre a regra operacional de gerar `{"id": ..., "status": "error", "message": "..."}` para operações não suportadas.

---

## 4. Consequências

- **Positivas:** conformidade total com os dois workloads públicos (`PASS` no `check_results.py`), manutenção de todos os 91 testes unitários e de integração passando, e eliminação de dependência de Docker para entrega.
- **Limitações / Pontos de atenção:** a primeira execução de `./run.sh` em um ambiente limpo exige o toolchain Rust/Cargo instalado e acesso ao cache/rede para baixar as crates listadas em `Cargo.lock` (ou pré-compilação via `cargo build --release`).
