# Persistent Storage Engine — Estrutura de Dados II (ED2)

Mecanismo de armazenamento persistente chave-valor (*storage engine*) em disco desenvolvido em **Rust** para o trabalho semestral da disciplina de **Estrutura de Dados II (UFRRJ)**.

O engine implementa integralmente as operações `PUT`, `GET`, `DELETE` e `VERIFY` sobre chaves inteiras de 64 bits sem sinal (`uint64` / `u64`) e valores UTF-8 de tamanho variável, utilizando arquivos próprios, protocolo **JSON Lines (JSONL)** em streaming, verificação de integridade com **CRC32** e durabilidade física via `fsync`.

**Repositório GitHub:** [https://github.com/RafaelFersiq/trabalho-ED2](https://github.com/RafaelFersiq/trabalho-ED2)

---

## Integrantes do Grupo

* **Andreza**
* **Eduardo**
* **Rafael**

---

## Linguagem, Pré-requisitos e Dependências

* **Ambiente de referência:** Linux (`x86_64`) com `bash`
* **Linguagem:** Rust (Edition `2021`, testado com `rustc 1.99.0` / compatível com Rust estável `1.75+`)
* **Ferramenta de build:** `cargo` (toolchain padrão via [rustup](https://rustup.rs/))
* **Dependências (`Cargo.toml`):**
  * `clap` (`4.5`, feature `derive`) — parsing da linha de comando
  * `serde` (`1.0`, feature `derive`) e `serde_json` (`1.0`) — serialização e parsing do protocolo JSONL
  * `crc32fast` (`1.4`) — cálculo e validação de checksums CRC32
  * `byteorder` (`1.5`) — codificação binária explícita em Little-Endian
  * `tempfile` (`3.10`, apenas `dev-dependencies`) — isolamento de diretórios temporários nos testes
* **Validação com script oficial:** Python 3 (`python3`) para executar `check_results.py`

> **Nota de compilação automática:** O script `./run.sh` verifica se o binário `target/release/engine` existe e está atualizado em relação a `Cargo.toml` e `src/`. Caso ainda não tenha sido compilado (ou após edições no código), o próprio `run.sh` executa `cargo build --release --quiet` automaticamente antes de processar o workload. Também é possível compilar manualmente com:
> ```bash
> cargo build --release
> ```

---

## Execução (`run.sh`)

O ponto de entrada obrigatório segue exatamente o contrato da disciplina:

```bash
./run.sh --data-dir CAMINHO --input CAMINHO --output CAMINHO
```

* O diretório `--data-dir` é criado automaticamente se ainda não existir.
* O diretório pai de `--output` também é criado automaticamente quando necessário.
* As operações do arquivo `--input` são processadas sequencialmente, preservando rigorosamente o campo `id`, e gerando exatamente uma linha JSON em `--output` por operação.
* Ao reutilizar o mesmo `--data-dir` em execuções subsequentes, o estado persistido em disco é reconstruído e preservado.

### Validação com os Workloads Públicos

A partir da raiz do projeto:

```bash
# 1. Primeira execução (setup: inserção, sobrescrita, remoção e verify)
./run.sh \
  --data-dir ./data-publica \
  --input workload-publico-ed2/workloads/public/persistence-setup.jsonl \
  --output setup-results.jsonl

python3 workload-publico-ed2/scripts/check_results.py \
  workload-publico-ed2/workloads/public/persistence-setup.expected.jsonl \
  setup-results.jsonl

# 2. Segunda execução em novo processo (preservando ./data-publica)
./run.sh \
  --data-dir ./data-publica \
  --input workload-publico-ed2/workloads/public/persistence-restart.jsonl \
  --output restart-results.jsonl

python3 workload-publico-ed2/scripts/check_results.py \
  workload-publico-ed2/workloads/public/persistence-restart.expected.jsonl \
  restart-results.jsonl
```

Ambos os comandos de verificação devem encerrar com `PASS`.

---

## Execução dos Testes do Grupo

O projeto possui testes unitários em `src/` e suítes de integração em `tests/`:

* `tests/wal_binary_crc_test.rs` — codificação binária Little-Endian, limites de payload e detecção de corrupção via CRC32;
* `tests/persistence_reopen_test.rs` — persistência após múltiplos ciclos de encerramento/reabertura, sobrescritas, *tombstones* e reinserção de chaves removidas;
* `tests/crash_recovery_test.rs` — recuperação após gravações parciais no fim do arquivo e rejeição de corrupção no meio do log;
* `tests/jsonl_workload_e2e_test.rs` — fluxo ponta a ponta JSONL para `put`, `get`, `delete`, `verify`, preservação de `id`, valores vazios/UTF-8/grandes e detecção de erro em arquivo corrompido.

Para executar toda a suíte:

```bash
cargo test
```

*(Opcional, caso o ambiente local não possua Cargo instalado nativamente, é possível rodar via contêiner `rust:1-slim` apenas para desenvolvimento local: `docker run --rm -v "$(pwd)":/usr/src/engine -w /usr/src/engine rust:1-slim cargo test`.)*

---

## Protocolo JSON Lines (JSONL)

Cada linha UTF-8 do arquivo de entrada contém um objeto JSON com `id` único, que é repetido na linha de resposta correspondente:

| Operação | Exemplo de Entrada | Exemplo de Saída |
| :--- | :--- | :--- |
| `put` | `{"id":1,"op":"put","key":10,"value":"alfa"}` | `{"id":1,"status":"ok"}` |
| `get` (encontrado) | `{"id":2,"op":"get","key":10}` | `{"id":2,"status":"ok","value":"alfa"}` |
| `get` (ausente/removido) | `{"id":3,"op":"get","key":99}` | `{"id":3,"status":"not_found"}` |
| `delete` | `{"id":4,"op":"delete","key":10}` | `{"id":4,"status":"ok"}` |
| `verify` (íntegro) | `{"id":5,"op":"verify"}` | `{"id":5,"status":"ok"}` |
| Erro operacional/integridade | *(qualquer falha)* | `{"id":5,"status":"error","message":"..."}` |

---

## Arquitetura Adotada

O engine segue uma arquitetura **Bitcask-style baseada em Write-Ahead Log (WAL) append-only**:

1. **Gravação sequencial (`WalWriter`):** toda operação de escrita (`PUT`) ou exclusão (`DELETE`, gravada como marcador *tombstone*) é serializada em formato binário com checksum CRC32, anexada ao final do arquivo `data.wal` e sincronizada fisicamente em disco com `fsync` (`sync_all`) antes de confirmar `status: "ok"`.
2. **Índice em memória (`HashMap<u64, RecordLocation>`):** o `StorageEngine` mantém em RAM apenas o mapeamento `chave -> (offset_em_bytes, tamanho_do_valor)` das chaves ativas — **os valores não são mantidos em RAM**.
3. **Leitura pontual (`WalReader`):** o `GET` localiza o offset em $O(1)$ no índice, faz um único `seek` direto no arquivo `data.wal`, lê exatamente o registro, recalcula e valida o CRC32 e devolve o valor.
4. **Reabertura e persistência:** ao iniciar um novo processo sobre o mesmo `--data-dir`, o engine percorre `data.wal` em streaming (`BufReader`), valida os checksums de todos os registros e reconstrói apenas o índice de chaves ativas (aplicando sobrescritas e removendo chaves com *tombstone*). Registros parciais no final do arquivo decorrentes de falha abrupta são truncados com segurança no último offset íntegro; corrupções no meio do arquivo retornam erro explícito.
5. **Verificação (`VERIFY`):** percorre o `data.wal` do início ao fim em streaming conferindo cabeçalhos, comprimentos e CRC32 de todos os registros persistidos, respondendo `ok` se tudo estiver íntegro ou `error` com mensagem descritiva caso contrário.

---

## Formato dos Arquivos Persistentes

No diretório `--data-dir`, o engine cria e controla os seguintes arquivos:

* **`data.wal`** *(obrigatório, criado automaticamente)*: log binário sequencial *append-only* composto por registros contíguos em formato **Little-Endian**:

```text
+---------------+------------+--------------+---------------+--------------------+
| CRC32 (4 B)   | Flags (1B) | Key (8 B)    | ValLen (4 B)  | Value (ValLen B)   |
+---------------+------------+--------------+---------------+--------------------+
```

  * `CRC32` (`u32` LE): checksum CRC32 calculado sobre `Flags + Key + ValLen + Value`.
  * `Flags` (`u8`): `0x01` para `PUT` (registro ativo) e `0x02` para `DELETE` (*tombstone*).
  * `Key` (`u64` LE): chave inteira sem sinal de 64 bits.
  * `ValLen` (`u32` LE): tamanho do campo `Value` em bytes (`0` para `DELETE`).
  * `Value` (`N` bytes): bytes UTF-8 do valor armazenado.

* **`metadata.json`** *(opcional, criado quando o subcomando auxiliar `init` é invocado)*: arquivo JSON com versão do engine e do formato de armazenamento.

---

## Limitações Conhecidas

* **Crescimento contínuo do arquivo de log:** como `data.wal` é estritamente *append-only* e não implementa compactação (*compaction*), múltiplas sobrescritas e deleções mantêm versões antigas e *tombstones* ocupando espaço em disco (embora não afetem a correção das leituras).
* **Índice de chaves em RAM:** embora os valores permaneçam exclusivamente em disco (permitindo datasets cujo volume de valores exceda a memória disponível), o mapa de metadados `HashMap<u64, RecordLocation>` reside em memória RAM; um número extremamente alto de chaves distintas teria como teto a RAM disponível para o índice.
* **Tempo de inicialização proporcional ao log:** na reabertura, o índice em RAM é reconstruído por varredura sequencial completa de `data.wal` ($O(N)$ no número total de registros gravados no histórico).
* **Acesso monoprocesso:** não há bloqueio distribuído ou controle de concorrência para múltiplos processos escrevendo simultaneamente no mesmo `--data-dir`.
* **Operações fora do escopo:** consultas por intervalo (`SCAN`) não são suportadas nesta entrega e retornam explicitamente `status: "error"`.
