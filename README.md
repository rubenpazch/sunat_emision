# sunat_emision

Emite comprobantes de pago electrónicos del Perú desde Ruby. El mismo comprobante sale **directo a SUNAT**, por un **OSE** o por **NubeFacT**: solo cambia el adaptador.

La gema valida el comprobante, genera el XML (UBL 2.1), lo firma con el certificado de la empresa, lo envía y lee la constancia (CDR).

| Adaptador | Quién firma | Qué necesita |
|---|---|---|
| `:sunat` | La empresa, con su certificado | Certificado digital y usuario secundario SOL |
| `:ose` | La empresa, con su certificado | Certificado digital y cuenta en un OSE |
| `:nubefact` | NubeFacT (PSE) | Cuenta de NubeFacT y su alta como PSE en SOL |
| `:simulated` | Nadie | Nada: para desarrollo y pruebas |

El adaptador `:sunat` está probado contra el ambiente beta de SUNAT. El de `:ose` usa el mismo servicio, pero todavía no se probó con un OSE real.

## Instalación

```ruby
gem "sunat_emision"
```

Ruby 3.2 o posterior.

## Uso

```ruby
require "sunat_emision"

certificate = SunatEmision::Certificate.from_p12(File.binread(ENV["CERT_PATH"]), ENV["CERT_PASSWORD"])
emisor = SunatEmision.adapter(:sunat, ruc: "20000000001", certificate: certificate,
                              user: ENV["SOL_USER"], password: ENV["SOL_PASSWORD"], environment: :production)

result = emisor.send_document(SunatEmision::Document.new(datos))
result.status        # "accepted", "rejected" o "sent"
result.message       # lo que respondió SUNAT
result.observations  # aceptado, pero con algo por corregir en los siguientes
result.xml           # el XML firmado: guárdalo
result.cdr           # la constancia: guárdala
```

Con `environment: :beta` (el valor por defecto) usa el usuario público de pruebas de SUNAT, y acepta un certificado autofirmado. Nada de lo enviado a beta tiene valor tributario.

Para cambiar de camino:

```ruby
SunatEmision.adapter(:nubefact, ruc: "20000000001", url: ENV["NUBEFACT_URL"], token: ENV["NUBEFACT_TOKEN"])
SunatEmision.adapter(:ose, ruc: "20000000001", certificate: certificate, url: "https://…/billService", login: "…", password: "…")
```

### El comprobante

Un hash con los códigos de los catálogos de SUNAT. Los importes van como texto o `BigDecimal`, nunca `Float`.

```ruby
datos = {
  type: "03",                       # 01 factura, 03 boleta, 07 nota de crédito
  series: "B001", number: 1, issued_on: "2026-12-23", currency: "PEN",
  issuer: { ruc: "20000000001", legal_name: "Empresa S.A.C.", trade_name: "Empresa",
            address: "Calle Ficticia 125", ubigeo: "080101", establishment_code: "0000" },
  customer: { document_type: "1", document_number: "99999999", name: "Persona Ficticia" }, # nil: no se identificó
  lines: [ { code: "P1", description: "Producto", unit: "NIU", quantity: 1,
             unit_price: "118.00", unit_value: "100.0000000000",  # con IGV y sin IGV
             value: "100.00", igv: "18.00", total: "118.00",
             affectation: "10" } ],                               # 10 gravado, 20 exonerado, 30 inafecto
  totals: { taxable: "100.00", exempt: "0.00", unaffected: "0.00", igv: "18.00", igv_rate: "18.00",
            advances: "0.00", gross: "118.00", payable: "118.00" }
}
```

Según el caso, además:

```ruby
# En una línea: descuento sin IGV. `unit_value` va sin descontar; `unit_price`, `value`, `igv` y `total`, ya descontados
discount: "10.00"

# Toda factura dice cómo se paga
payment: { terms: "cash" }
payment: { terms: "credit", installments: [ { amount: "118.00", due_on: "2027-01-22" } ] }

# Anticipos ya emitidos que se descuentan (04 gravado, 05 exonerado, 06 inafecto).
# Los totales van con el anticipo ya restado; `gross` es el total sin restar.
advances: [ { type: "03", series: "B001", number: 7, value: "42.37", igv: "7.63", total: "50.00", discount: "04" } ]

# Lo que anula o corrige una nota de crédito (motivos del catálogo 09)
modifies: { type: "03", series: "B001", number: 1, reason_code: "01", reason: "Anulación de la operación" }

# Solo NubeFacT lo usa: este comprobante es de un anticipo
advance: true
```

`document.errors` dice todo lo que está mal, y `send_document` no envía nada si hay errores (`InvalidDocument`). `document.qr_text(result.digest)` da el texto del QR impreso.

### Cuando no hay respuesta

`ProviderUnavailable` significa que **no se sabe** si el comprobante llegó. Vuelve a enviar el mismo, por el mismo adaptador:

```ruby
emisor.send_document(document, retrying: true)
```

Si SUNAT ya lo tenía, la gema recupera su constancia. **No lo envíes por otro adaptador ni con otro número**: quedaría emitido dos veces. Cambia de adaptador solo para los comprobantes nuevos, y de preferencia con otra serie.

`retrying: true` va solo si ese comprobante ya se envió antes. Sin él, un número que SUNAT ya tiene se responde como rechazado, porque es de otro comprobante.

`AuthenticationError` (usuario, clave o token) es un `ProviderUnavailable`: el comprobante está bien y no se emitió.

`emisor.check(document)` consulta uno ya enviado, y `emisor.files(document)` recupera su XML y su CDR. SUNAT solo permite consultar series que empiezan con `F`, y no en beta: de una boleta, guarda el XML y el CDR cuando llegan. Si una boleta reintentada queda como `sent` con el código 1033, SUNAT ya la tiene: confírmala en su consulta de validez.

### Cuando la rechazan

| Código | Qué pasó | Qué hacer |
|---|---|---|
| 1000 a 1999 | SUNAT no la registró | Corregir y enviar con el mismo número (`result.number_reusable?`) |
| 2000 a 3999 | Rechazada: el número ya se usó | Corregir y emitir con un número nuevo |
| 4000 o más | Aceptada con observaciones | Corregir en los siguientes |

## Antes de pasar a producción con SUNAT directo

1. Obtén el certificado digital de la empresa y regístralo en SOL («Actualización de certificado digital»).
2. Crea un usuario secundario SOL con el perfil de envío de documentos electrónicos.
3. Usa series que no se hayan usado en otro sistema.

## Qué no hace

- Notas de débito, guías de remisión, retenciones y percepciones.
- Resumen diario y comunicación de baja: las boletas se envían una por una, y se anula con nota de crédito.
- Detracciones, exportación, operaciones gratuitas, ISC e ICBPER.
- Descuentos globales (solo por línea), y descuentos por NubeFacT. En una nota de crédito, el valor unitario va ya descontado.
- El PDF o ticket impreso.
- Recordar series, números o plazos: eso es de tu aplicación.

La empresa que emite responde ante SUNAT por sus comprobantes. Revisa los primeros con su contador.

## Seguridad

El certificado y las claves van fuera del código. La gema no los muestra en `inspect` ni en sus errores.

## Desarrollo

```sh
bundle install
bundle exec rspec                # sin red
SUNAT_BETA=1 bundle exec rspec   # además envía a la beta de SUNAT
bundle exec rubocop
```

Para publicar una versión: cambia `version.rb` y `CHANGELOG.md`, y sube el tag `vX.Y.Z`. GitHub Actions la envía a RubyGems (Trusted Publishing, sin claves guardadas).

## Referencias

- [Guías y manuales de SUNAT](https://orientacion.sunat.gob.pe/11-guias-y-manuales) (manual del programador, guías XML UBL 2.1)
- [Greenter](https://github.com/thegreenter/greenter), la biblioteca equivalente en PHP

## Licencia

MIT
