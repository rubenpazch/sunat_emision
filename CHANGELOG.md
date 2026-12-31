# Cambios

## 0.2.0 (2026-12-28)

- Descuento por línea (`discount`, sin IGV) en facturas y boletas, directo a SUNAT o por OSE. NubeFacT lo rechaza por ahora.
- El precio unitario con IGV conserva sus decimales cuando tiene más de dos.

## 0.1.0 (2026-12-23)

- Facturas, boletas y notas de crédito en UBL 2.1: contado y crédito con cuotas, anticipos, gravado, exonerado e inafecto.
- Validación antes de enviar, firma XMLDSig y lectura de la constancia (CDR).
- Adaptadores: SUNAT directo, OSE, NubeFacT y simulado.
