RSpec.describe SunatEmision::Adapters::Sunat do
  let(:http) { Receipts::FakeHttp.new }
  let(:production) { described_class.new(ruc: Receipts::RUC, certificate: certificate, user: "VENTAS01", password: "a<b&c", environment: :production, http: http) }
  let(:accepted) { soap("<r><applicationResponse>#{cdr_zip}</applicationResponse></r>") }

  def status(code, message, content = nil)
    soap("<r><statusCdr>#{"<content>#{content}</content>" if content}<statusCode>#{code}</statusCode><statusMessage>#{message}</statusMessage></statusCdr></r>")
  end

  it "sends the signed receipt and keeps the answer" do
    http.add(accepted)
    result = production.send_document(document)
    expect(result).to have_attributes(status: "accepted", accepted?: true, code: "0", message: "Ha sido aceptada", observations: [], cdr: include("ApplicationResponse"))
    expect(result.digest).to eq(SunatEmision::Signer.digest_of(result.xml))

    asked = http.asked.first
    expect(asked[:url]).to eq(described_class::SEND[:production])
    expect(asked[:headers]).to include("SOAPAction" => "urn:sendBill")
    body = Nokogiri::XML(asked[:body], &:strict).remove_namespaces!
    expect([ "//Username", "//Password", "//sendBill/fileName" ].map { |path| body.at_xpath(path).text }).to eq([ "20000000001VENTAS01", "a<b&c", "20000000001-03-B001-1.zip" ])
    expect(SunatEmision::ZipFile.unpack(Base64.decode64(body.at_xpath("//contentFile").text))).to eq(result.xml)
  end

  it "uses the public user of the test service" do
    http.add(accepted)
    described_class.new(ruc: Receipts::RUC, certificate: certificate, http: http).send_document(document)
    expect(http.asked.first).to include(url: described_class::SEND[:beta], body: include("20000000001MODDATOS"))
  end

  it "tells an accepted receipt with observations from a rejected one" do
    http.add(soap("<applicationResponse>#{cdr_zip(notes: [ '4312 - El importe no coincide' ])}</applicationResponse>"),
             soap("<applicationResponse>#{cdr_zip(code: '4252', reference: 'B001-00000001')}</applicationResponse>"),
             soap("<applicationResponse>#{cdr_zip(code: '2800', description: 'Dato no válido')}</applicationResponse>"))
    expect(production.send_document(document)).to have_attributes(status: "accepted", observations: [ "4312 - El importe no coincide" ])
    expect(production.send_document(document)).to be_accepted
    expect(production.send_document(document)).to have_attributes(status: "rejected", message: "Dato no válido", cdr: be_a(String))
  end

  it "rejects what SUNAT refuses to read" do
    http.add(soap_fault("soap-env:Client.2335", "El documento electrónico ingresado ha sido alterado", "Incorrect reference digest value"))
    expect(production.send_document(document)).to have_attributes(status: "rejected", code: "2335", message: "El documento electrónico ingresado ha sido alterado: Incorrect reference digest value", cdr: nil)
  end

  it "says whether the number of a rejected receipt can be used again" do
    http.add(*%w[1001 2335 1033].map { |code| soap_fault("soap-env:Client.#{code}", "No") }, accepted)
    expect(Array.new(4) { production.send_document(document).number_reusable? }).to eq([ true, false, false, false ])
  end

  it "does not take for issued what failed on the way" do
    http.add(soap_fault("soap-env:Server", "0100", "El sistema no puede responder"), soap_fault("soap-env:Client.0102", "Usuario o contraseña incorrectos"),
             SunatEmision::Http::Response.new(401, ""), SunatEmision::Http::Response.new(503, "<html>"), soap("<r/>"),
             soap("<applicationResponse>bm8=</applicationResponse>"), soap("<applicationResponse>#{cdr_zip(reference: 'B001-2')}</applicationResponse>"), SunatEmision::ProviderUnavailable.new("no respondió"))
    [ [ SunatEmision::ProviderUnavailable, /0100 El sistema/ ], [ SunatEmision::AuthenticationError, /0102 Usuario/ ], [ SunatEmision::AuthenticationError, /clave SOL/ ],
      [ SunatEmision::ProviderUnavailable, /503/ ], [ SunatEmision::ProviderUnavailable, /sin la constancia/ ], [ SunatEmision::ProviderUnavailable, /no es un ZIP/ ],
      [ SunatEmision::ProviderUnavailable, /otro comprobante/ ], [ SunatEmision::ProviderUnavailable, /no respondió/ ] ].each do |kind, message|
      expect { production.send_document(document) }.to raise_error(kind, message)
    end
  end

  describe "a number SUNAT already has" do
    let(:repeated) { soap_fault("soap-env:Client.1033", "El comprobante fue registrado previamente con otros datos") }

    it "is of another receipt when this one was never sent" do
      http.add(repeated)
      expect(production.send_document(document)).to have_attributes(status: "rejected", code: "1033")
      expect(http.asked.size).to eq(1)
    end

    it "is this one when its answer did not arrive: it is asked for" do
      http.add(repeated, status("0004", "La constancia existe", cdr_zip))
      expect(production.send_document(document, retrying: true)).to have_attributes(status: "accepted", cdr: be_a(String), xml: be_a(String))
      expect(http.asked.last).to include(url: described_class::CONSULT[:production], body: include("getStatusCdr", "<serieComprobante>B001</serieComprobante>"))
    end

    it "stays as sent with a boleta, which SUNAT does not let ask for" do
      http.add(repeated, status("0010", ""), status("0010", "Solo series F"))
      expect(production.send_document(document, retrying: true)).to have_attributes(status: "sent", code: "1033", xml: be_a(String))
    end

    it "stays as sent while SUNAT does not find it" do
      http.add(repeated, status("0127", "No hay constancia"), status("0011", "No existe"))
      expect(production.send_document(document, retrying: true)).to have_attributes(status: "sent", digest: be_a(String))
    end
  end

  it "asks for a receipt" do
    { "0001" => "accepted", "0002" => "rejected", "0003" => "accepted", "0011" => "not_found" }.each do |code, expected|
      http.add(status("0127", "No hay constancia"), status(code, "Respuesta"))
      expect(production.check(document)).to have_attributes(status: expected, code: code)
    end
    http.add(status("0127", ""), status("0008", "RUC no inscrito"), status("0127", ""), status("0010", "Solo series F"))
    expect { production.check(document) }.to raise_error(SunatEmision::ProviderUnavailable, /0008/)
    expect { production.check(document) }.to raise_error(an_instance_of(SunatEmision::Error).and(having_attributes(message: /Solo series F/)))
    http.add(soap_fault("ns0:0102", "Usuario incorrecto"))
    expect { production.check(document) }.to raise_error(SunatEmision::AuthenticationError)
    expect { described_class.new(ruc: Receipts::RUC, certificate: certificate, http: http).check(document) }.to raise_error(SunatEmision::Error, /no permite consultar/)
  end

  it "gives the files again" do
    http.add(status("0004", "", cdr_zip))
    expect(production.files(document)).to match("xml" => include("<ds:Signature"), "cdr" => include("ApplicationResponse"))
  end

  it "sends nothing that is wrong, of another company or with an expired certificate" do
    expect { production.send_document(document(number: 0)) }.to raise_error(SunatEmision::InvalidDocument)
    other = data.tap { |values| values[:issuer] = values[:issuer].merge(ruc: "20100070970") }
    expect { production.send_document(SunatEmision::Document.new(other)) }.to raise_error(SunatEmision::InvalidDocument, /20100070970/)
    expect(http.asked).to be_empty
    expect { described_class.new(ruc: Receipts::RUC, certificate: certificate(to: Time.now - 30)) }.to raise_error(SunatEmision::CertificateError)
    expect { described_class.new(ruc: Receipts::RUC, certificate: certificate, environment: :production) }.to raise_error(ArgumentError, /clave SOL/)
    expect { described_class.new(ruc: Receipts::RUC, certificate: certificate, environment: :otro) }.to raise_error(ArgumentError, /ambiente/)
  end

  it "never shows the password" do
    expect(production.inspect).to eq("#<SunatEmision::Adapters::Sunat ruc=20000000001 e-factura.sunat.gob.pe>")
    expect(SunatEmision::SoapClient.new(user: "u", password: "secreta").inspect).not_to include("secreta")
  end
end

RSpec.describe SunatEmision::Adapters::Ose do
  it "sends the same receipt to the address and with the user of the OSE" do
    http = Receipts::FakeHttp.new(soap("<applicationResponse>#{cdr_zip}</applicationResponse>"))
    ose = described_class.new(ruc: Receipts::RUC, certificate: certificate, url: "https://ose.example.org/billService", login: "usuario", password: "x", http: http)
    expect(ose.send_document(document)).to be_accepted
    expect(http.asked.first).to include(url: "https://ose.example.org/billService", body: include("<wsse:Username>usuario</wsse:Username>"))
    expect { ose.check(document) }.to raise_error(SunatEmision::Error, /no permite consultar/)
  end
end
