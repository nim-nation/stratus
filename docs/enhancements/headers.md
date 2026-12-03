# Headers sin copias

## Estado

- `requestOf` copia **todos** los headers a `seq[Header]`: una sola
  asignación desde el cambio (antes crecía geométricamente), pero sigue
  copiando nombres y valores.
- `header(name)` es un scan lineal con `cmpIgnoreCase`.
- Los nombres conocidos ya tienen `TagId` en `HttpTags`; no se usan en el request.

## Propuesta

1. Registrar los nombres que la app usa en `seal()` (tope 511) y guardar
   `(TagId, value)` en el `Request`, o una vista al `HttpMsg`.
2. `header(name)` compara enteros (TagId) y copia **solo** el valor pedido.
3. Para tests sin socket, mantener un `Headers` de valores; el `Request` puede
   tener una unión `live`/`value`.
4. `HttpMsg` es move-only: la vista live no debe copiarlo, solo apuntar
   mientras la conexión vive (que es todo el dispatch).

## Ganancia esperada

- 1–3% throughput, p99 −5–10% (estimado).
- Mayor si la app tiene muchos headers o headers largos.

## Riesgos

- El `Request` debe seguir siendo testeable sin socket.
- La vista live agrega un puntero; hay que garantizar que no sobreviva al
  dispatch.

## Estado

Parcial: preasignación y método lazy implementados. La vista TagId queda
pendiente.
