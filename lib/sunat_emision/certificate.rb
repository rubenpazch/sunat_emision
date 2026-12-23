module SunatEmision
  # The digital certificate of the issuer (the free CDT of SUNAT or a bought one)
  class Certificate
    attr_reader :certificate, :key

    # @param content [String] the bytes of the .p12 or .pfx file
    def self.from_p12(content, password)
      bundle = OpenSSL::PKCS12.new(content, password)
      new(bundle.certificate, bundle.key)
    rescue OpenSSL::PKCS12::PKCS12Error => e
      raise CertificateError, "No se pudo abrir el certificado: la clave no es correcta o el archivo está dañado" unless e.message.match?(/unsupported/i)

      raise CertificateError, "El certificado usa un cifrado antiguo que OpenSSL 3 no abre: conviértelo con «openssl pkcs12 -legacy»"
    end

    # @param content [String] the certificate and its private key, in PEM
    def self.from_pem(content, password = nil)
      # An empty password, or OpenSSL would ask for it in the terminal
      new(OpenSSL::X509::Certificate.new(content), OpenSSL::PKey.read(content, password || ""))
    rescue OpenSSL::X509::CertificateError, OpenSSL::PKey::PKeyError
      raise CertificateError, "No se pudo leer el certificado: falta una de sus partes o la clave no es correcta"
    end

    def initialize(certificate, key)
      raise CertificateError, "El certificado no trae su clave privada" unless certificate && key
      raise CertificateError, "La clave privada no es la de este certificado" unless certificate.check_private_key(key)
      raise CertificateError, "El certificado debe ser RSA" unless key.is_a?(OpenSSL::PKey::RSA)

      @certificate = certificate
      @key = key
    end

    def expires_at = certificate.not_after
    def subject = certificate.subject.to_utf8

    def current!(now = Time.now)
      raise CertificateError, "El certificado venció el #{expires_at.strftime('%d/%m/%Y')}" if now > expires_at
      raise CertificateError, "El certificado todavía no es válido" if now < certificate.not_before

      self
    end

    # Never the key, not even in a log
    def inspect = "#<SunatEmision::Certificate vence=#{expires_at.strftime('%Y-%m-%d')}>"
  end
end
