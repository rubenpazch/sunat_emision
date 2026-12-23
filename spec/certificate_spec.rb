RSpec.describe SunatEmision::Certificate do
  let(:p12) { OpenSSL::PKCS12.create("clave", "prueba", Receipts::KEY, self_signed).to_der }

  it "opens a .p12 and a PEM" do
    expect(described_class.from_p12(p12, "clave").subject).to include("CN=20000000001")
    expect(described_class.from_pem(self_signed.to_pem + Receipts::KEY.to_pem).expires_at).to be > Time.now
    locked = Receipts::KEY.to_pem(OpenSSL::Cipher.new("aes-256-cbc"), "clave")
    expect(described_class.from_pem(self_signed.to_pem + locked, "clave").key.to_der).to eq(Receipts::KEY.to_der)
    expect { described_class.from_pem(self_signed.to_pem + locked) }.to raise_error(SunatEmision::CertificateError)
  end

  it "says what is wrong with it" do
    expect { described_class.from_p12(p12, "otra") }.to raise_error(SunatEmision::CertificateError, /clave no es correcta/)
    expect { described_class.from_p12("nada", "clave") }.to raise_error(SunatEmision::CertificateError)
    expect { described_class.from_pem(self_signed.to_pem) }.to raise_error(SunatEmision::CertificateError, /falta una de sus partes/)
    expect { described_class.new(self_signed, nil) }.to raise_error(SunatEmision::CertificateError, /clave privada/)
    expect { described_class.new(self_signed, OpenSSL::PKey::RSA.new(2048)) }.to raise_error(SunatEmision::CertificateError, /no es la de este/)
    expect { certificate(to: Time.now - 30).current! }.to raise_error(SunatEmision::CertificateError, /venció/)
    expect { certificate(from: Time.now + 60).current! }.to raise_error(SunatEmision::CertificateError, /todavía/)
  end

  it "says that an old file has to be converted" do
    allow(OpenSSL::PKCS12).to receive(:new).and_raise(OpenSSL::PKCS12::PKCS12Error, "PKCS12_parse: unsupported")
    expect { described_class.from_p12("x", "clave") }.to raise_error(SunatEmision::CertificateError, /-legacy/)
  end

  it "never shows its key" do
    expect(certificate.inspect).to match(/\A#<SunatEmision::Certificate vence=[\d-]+>\z/)
  end
end
