# Historial de benchmarks

Cada corrida de `benchmarks/run.sh` deja una copia versionable acá:

```text
<stamp>-<commit>-<label>.tsv   # resultados medianos + metadatos en líneas "#"
index.tsv                      # resumen largo, una fila por app+endpoint
```

`results.tsv` y `results-runs.tsv` siguen siendo el “último run”. El historial
es la traza: no se pisa entre corridas.

## Correr un pre/post

```sh
cd stratus

# Antes del cambio.
LABEL=pre-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh

# Después del cambio.
LABEL=post-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh

./benchmarks/compare.sh \
  benchmarks/history/<stamp-pre>-<sha>-pre-groups.tsv \
  benchmarks/history/<stamp-post>-<sha>-post-groups.tsv
```

`compare.sh` marca `CHANGE` cuando req/s o p99 se mueven más de ±3% (el
umbral de AGENTS). Es un reporte, no un test de CI: la varianza entre corridas
en la misma máquina puede llegar a ±5%.

## Formato

Encabezado del archivo de corrida:

```text
# timestamp=20261205T180000Z
# commit=5df5948
# dirty=1
# label=pre-groups
# machine=Darwin_arm64
# cpu=Apple M4 Max
# nimony=0.6.5 [macosx; arm64]
# pool=4
# duration_s=3
# concurrency=50
# runs=5
# endpoints=text users mw big
# only=stratus
app	endpoint	req_s	mean_ms	p99_ms	cpu_pct	rss_mb
```

`compare.sh` ignora las líneas `#` y avisa si las máquinas no coinciden.
No compares corridas de máquinas distintas como si fueran una regresión.

Los archivos `*-router-scale-*.tsv` usan otro esquema
(`config routes groups target req_s p99_ms`) y metadatos propios; no pasan
por `compare.sh`. Sirven para la traza de `seal()` y first/last/404.

## Política

- Commiteá el baseline y el post de un cambio de router/runtime.
- Para corridas exploratorias usá `HISTORY=0` o dejá el archivo sin commitear.
- Restaurá `benchmarks/results.tsv` y `results-runs.tsv` después de una
  corrida oficial salvo que quieras publicar esa tabla.
- El label debe describir el cambio, no la fecha: `pre-groups`,
  `post-groups`, `post-cycle-guard`, etc.
