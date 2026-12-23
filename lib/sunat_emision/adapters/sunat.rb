module SunatEmision
  module Adapters
    # Straight to SUNAT («SEE - Del Contribuyente»), signed with the certificate
    # of the issuer. Facturas, boletas and their notes go one by one with
    # sendBill: no daily summary is needed (RS 114-2019, art. 2).
    class Sunat
      SEND = {
        production: "https://e-factura.sunat.gob.pe/ol-ti-itcpfegem/billService",
        beta: "https://e-beta.sunat.gob.pe/ol-ti-itcpfegem-beta/billService"
      }.freeze
      # The test service has none
      CONSULT = { production: "https://e-factura.sunat.gob.pe/ol-it-wsconscpegem/billConsultService" }.freeze

      WRONG_ACCESS = (101..113)
      ALREADY_THERE = "1033"
      # Below 1000 it failed on their side; from there on, the receipt is wrong
      WRONG_DOCUMENT = (1000..3999)
      ACCEPTED = "0001"
      REJECTED = "0002"
      VOIDED = "0003"
      NOT_THERE = "0011"
      # It only answers about series that start with F (manual of SUNAT, annex 2)
      NOT_CONSULTED = %w[0009 0010].freeze

      # @param user [String] the secondary SOL user, without the RUC
      # @param certificate [Certificate]
      # @param environment [Symbol] beta or production. Beta has its own public
      #   user and keeps nothing.
      def initialize(ruc:, certificate:, user: nil, password: nil, environment: :beta, http: Http.new)
        environment = environment.to_sym
        raise ArgumentError, "El ambiente es beta o production" unless SEND.key?(environment)

        user, password = "MODDATOS", "moddatos" if environment == :beta
        raise ArgumentError, "Falta el usuario o la clave SOL" if [ user, password ].any? { |value| value.to_s.empty? }

        setup(ruc: ruc, certificate: certificate, login: "#{ruc}#{user}", password: password, http: http,
              send_url: SEND.fetch(environment), consult_url: CONSULT[environment])
      end

      # @param retrying [Boolean] it was sent before and the answer did not
      #   arrive. Without it, a number SUNAT already has is of another receipt.
      # @return [Result]
      def send_document(document, retrying: false)
        signed = prepare(document)
        answer = @soap.call(@send_url, :sendBill, fileName: "#{document.file_name}.zip", contentFile: Base64.strict_encode64(ZipFile.pack("#{document.file_name}.xml", signed.xml)))
        content = answer.at_xpath("//applicationResponse")&.text
        raise ProviderUnavailable, "SUNAT respondió sin la constancia" if content.to_s.empty?

        from_cdr(document, content, signed)
      rescue SoapClient::Fault => e
        failed(document, e, signed, retrying)
      end

      # Asks SUNAT for a receipt. Not in beta, and not for boletas nor their notes.
      # @return [Result]
      def check(document)
        raise Error, "Este servicio no permite consultar comprobantes" unless @consult_url

        cdr = consult(document, :getStatusCdr)
        content = cdr.at_xpath("//content")&.text
        return from_cdr(document, content, prepare(document)) unless content.to_s.empty?

        state = consult(document, :getStatus)
        code, message = %w[statusCode statusMessage].map { |name| state.at_xpath("//#{name}")&.text }
        status = { ACCEPTED => "accepted", REJECTED => "rejected", VOIDED => "accepted", NOT_THERE => "not_found" }[code]
        raise Error, "SUNAT no permite consultar este comprobante: #{message}" if NOT_CONSULTED.include?(code)
        raise ProviderUnavailable, "SUNAT no pudo consultarlo: #{code} #{message}" unless status

        Result.new(status: status, code: code, message: message)
      rescue SoapClient::Fault => e
        raise unavailable(e)
      end

      # @return [Hash] "xml" and "cdr", those that there are
      def files(document)
        { "xml" => prepare(document).xml, "cdr" => check(document).cdr }.compact
      end

      # The signed XML, without sending it
      # @return [Signer::Signed]
      def prepare(document)
        document.validate!
        raise InvalidDocument, [ "El comprobante es del RUC #{document.issuer['ruc']} y esta cuenta del #{@ruc}" ] if document.issuer["ruc"] != @ruc

        @signer.call(XmlBuilder.new(document).call)
      end

      # Without the password
      def inspect = "#<#{self.class} ruc=#{@ruc} #{URI(@send_url).host}>"

      private

      def setup(ruc:, certificate:, login:, password:, http:, send_url:, consult_url:)
        @ruc = ruc.to_s
        @signer = Signer.new(certificate.current!)
        @soap = SoapClient.new(user: login, password: password, http: http)
        @send_url = send_url
        @consult_url = consult_url
      end

      def consult(document, operation)
        @soap.call(@consult_url, operation, rucComprobante: @ruc, tipoComprobante: document.type, serieComprobante: document.series, numeroComprobante: document.number)
      end

      def from_cdr(document, content, signed)
        cdr = Cdr.from_zip(Base64.decode64(content))
        raise ProviderUnavailable, "SUNAT respondió por otro comprobante (#{cdr.reference})" unless same?(cdr.reference, document)

        Result.new(status: cdr.status, code: cdr.code, message: cdr.description, observations: cdr.observations, digest: signed.digest, xml: signed.xml, cdr: cdr.xml)
      rescue ZipFile::Damaged => e
        raise ProviderUnavailable, e.message
      end

      # SUNAT may write the number with zeros in front
      def same?(reference, document)
        series, number = reference.to_s.split("-").last(2)
        reference.nil? || (series == document.series && number.to_i == document.number)
      end

      def failed(document, fault, signed, retrying)
        number = fault.code.to_i
        raise unavailable(fault) unless WRONG_DOCUMENT.cover?(number)
        return already_there(document, fault, signed) if fault.code == ALREADY_THERE && retrying

        Result.new(status: "rejected", code: fault.code, message: fault.message, digest: signed.digest, xml: signed.xml)
      end

      # It arrived the first time: what matters is what SUNAT answered then
      def already_there(document, fault, signed)
        found = answer_of(document) || Result.new(status: "sent", code: fault.code, message: fault.message)
        found.digest ||= signed.digest
        found.xml ||= signed.xml
        found
      end

      # nil: it cannot be known now, or never (boletas)
      def answer_of(document)
        result = check(document) if @consult_url
        result unless result&.not_found?
      rescue Error
        nil
      end

      def unavailable(fault)
        kind = WRONG_ACCESS.cover?(fault.code.to_i) ? AuthenticationError : ProviderUnavailable
        kind.new("SUNAT: #{[ fault.code, fault.message ].compact.join(' ')}")
      end
    end
  end
end
