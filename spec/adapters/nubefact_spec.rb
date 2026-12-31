# The answers are those of the demo account of NubeFacT (2026-12-22)
RSpec.describe SunatEmision::Adapters::Nubefact do
  let(:http) { Receipts::FakeHttp.new }
  let(:nubefact) { described_class.new(ruc: Receipts::RUC, url: "https://api.nubefact.com/api/v1/x", token: "t0k", http: http) }
  let(:accepted) { { aceptada_por_sunat: true, sunat_responsecode: "0", sunat_description: "Ha sido ACEPTADA", codigo_hash: "abc=", key: "k1" } }
  let(:waiting) { { aceptada_por_sunat: false, sunat_responsecode: nil, sunat_soap_error: "", codigo_hash: "abc=", cadena_para_codigo_qr: "20000000001 | 03 | B001 | 000001 | 18.00 | 118.00 | 23/12/2026 | - | - | abc= |" } }

  def error(code, text) = { "codigo" => code, "errors" => text }
  def asked = JSON.parse(http.asked.last[:body])

  it "sends a factura on credit that deducts its advance" do
    http.add(accepted)
    receipt = factura(lines: [ [ "300.00", "10" ] ], advances: [ advance("100.00", type: "01", series: "F001") ], payment: { terms: "credit", installments: [ { amount: "200.00", due_on: "2027-01-22" } ] })
    expect(nubefact.send_document(receipt)).to have_attributes(status: "accepted", digest: "abc=", ticket: "k1")
    expect(http.asked.last[:headers]).to include("Authorization" => "t0k")
    expect(asked).to include("operacion" => "generar_comprobante", "tipo_de_comprobante" => 1, "sunat_transaction" => 4, "fecha_de_emision" => "23-12-2026", "cliente_tipo_de_documento" => "6",
                             "total_anticipo" => "84.75", "total_gravada" => "169.49", "total_igv" => "30.51", "total" => "200.00",
                             "fecha_de_vencimiento" => "22-01-2027", "venta_al_credito" => [ { "cuota" => 1, "fecha_de_pago" => "22-01-2027", "importe" => "200.00" } ])
    expect(asked["items"]).to match([ include("anticipo_regularizacion" => false, "total" => "300.00", "tipo_de_igv" => 1),
                                      include("anticipo_regularizacion" => true, "anticipo_documento_serie" => "F001", "anticipo_documento_numero" => 7, "total" => "100.00") ])
  end

  it "sends a credit note, a boleta to nobody and the receipt of an advance" do
    http.add(accepted, waiting, waiting)
    nubefact.send_document(credit_note)
    expect(asked).to include("tipo_de_comprobante" => 3, "serie" => "BC01", "documento_que_se_modifica_tipo" => 2, "documento_que_se_modifica_numero" => 5, "tipo_de_nota_de_credito" => 1)
    expect(nubefact.send_document(document)).to be_sent
    expect(asked).to include("cliente_tipo_de_documento" => "-", "cliente_denominacion" => "CLIENTE VARIOS", "sunat_transaction" => 1)
    nubefact.send_document(document(advance: true))
    expect(asked).to include("sunat_transaction" => 4)
  end

  it "asks for the receipt that was already there, unless the number is of another one" do
    http.add(error(23, "Este documento ya existe en NubeFacT"), waiting, error(23, "Ya existe"), waiting)
    expect(nubefact.send_document(document)).to be_sent
    expect(asked).to include("operacion" => "consultar_comprobante", "serie" => "B001", "numero" => 1)
    expect(nubefact.send_document(document(lines: [ [ "50.00", "10" ] ]))).to have_attributes(status: "rejected", message: /otro comprobante/)
  end

  it "tells what is wrong with the receipt from what is wrong with the account or SUNAT" do
    http.add(error(21, "No puedes emitir con esta serie"), waiting.merge(sunat_responsecode: "2800", sunat_description: "Dato no válido"), error(11, "El Token no es correcto"), error(40, "Error interno"),
             SunatEmision::Http::Response.new(500, "{}"), SunatEmision::Http::Response.new(502, "<html>"))
    expect(nubefact.send_document(document)).to have_attributes(status: "rejected", message: /serie/)
    expect(nubefact.send_document(document)).to have_attributes(status: "rejected", code: "2800")
    expect { nubefact.send_document(document) }.to raise_error(SunatEmision::AuthenticationError, /Token/)
    3.times { expect { nubefact.send_document(document) }.to raise_error(SunatEmision::ProviderUnavailable, /NubeFacT/) }
  end

  it "does not send a discount, which was not tried yet" do
    expect { nubefact.send_document(with_discount(document)) }.to raise_error(SunatEmision::InvalidDocument, /descuentos/)
    expect(http.asked).to be_empty
  end

  it "asks for a receipt" do
    http.add(accepted, error(24, "No existe"))
    expect(nubefact.check(document)).to be_accepted
    expect(nubefact.check(document)).to be_not_found
  end

  it "takes the files that are ready, only from their servers and without the token" do
    links = { enlace_del_xml: "https://www.nubefact.com/cpe/1.xml", enlace_del_cdr: "" }
    http.add(links, SunatEmision::Http::Response.new(200, "<Invoice/>"), { enlace_del_xml: "https://nubefact.com.example.org/1.xml" }, links, SunatEmision::Http::Response.new(404, ""))
    expect(nubefact.files(document)).to eq("xml" => "<Invoice/>")
    expect(http.asked.last).to eq(url: "https://www.nubefact.com/cpe/1.xml")
    expect { nubefact.files(document) }.to raise_error(SunatEmision::ProviderUnavailable, /inesperado/)
    expect { nubefact.files(document) }.to raise_error(SunatEmision::ProviderUnavailable, /404/)
  end

  it "issues only for the company of the account, and does not show the token" do
    other = data.tap { |values| values[:issuer] = values[:issuer].merge(ruc: "20100070970") }
    expect { nubefact.send_document(SunatEmision::Document.new(other)) }.to raise_error(SunatEmision::InvalidDocument, /20100070970/)
    expect(nubefact.inspect).not_to include("t0k")
    expect { described_class.new(ruc: Receipts::RUC, url: "", token: "x") }.to raise_error(ArgumentError)
  end
end
