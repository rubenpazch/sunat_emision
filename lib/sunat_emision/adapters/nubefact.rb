module SunatEmision
  module Adapters
    # With the JSON API of NubeFacT (nubefact.com/integracion), a PSE: it makes
    # the XML, signs it with its certificate and sends it. It does not check the
    # amounts: ours must be right.
    class Nubefact
      TYPES = { Catalogs::FACTURA => 1, Catalogs::BOLETA => 2, Catalogs::CREDIT_NOTE => 3 }.freeze
      TAX_TYPES = { "10" => 1, "20" => 8, "30" => 9 }.freeze
      CURRENCIES = { "PEN" => 1, "USD" => 2 }.freeze
      INTERNAL_SALE = 1
      WITH_ADVANCES = 4

      WRONG_ACCESS = [ 10, 11, 12 ].freeze
      ALREADY_THERE = 23
      NOT_THERE = 24
      # Of this receipt; any other error is of the account or of the service
      REFUSED = [ 20, 21, 22 ].freeze
      FILE_HOSTS = /(\A|\.)(nubefact\.com|pse\.pe)\z/

      # @param ruc [String] the company of the account: it issues for that one, whatever the receipt says
      # @param pdf [String] A4, A5 or TICKET
      def initialize(ruc:, url:, token:, pdf: "TICKET", http: Http.new)
        raise ArgumentError, "Falta la dirección o el token de NubeFacT" if [ url, token ].any? { |value| value.to_s.empty? }

        @ruc = ruc.to_s
        @url = url
        @token = token
        @pdf = pdf
        @http = http
      end

      # @return [Result] a boleta stays as «sent» until the summary of the day
      def send_document(document, retrying: false)
        ready!(document)
        answer = post(payload(document))
        return existing(document) if answer["codigo"] == ALREADY_THERE

        result_of(answer)
      end

      # @return [Result]
      def check(document)
        answer = query(document)
        return Result.new(status: "not_found", code: NOT_THERE.to_s, message: answer["errors"]) if answer["codigo"] == NOT_THERE

        result_of(answer)
      end

      # @return [Hash] "xml" and "cdr", those that are ready
      def files(document)
        answer = query(document)
        { "xml" => answer["enlace_del_xml"], "cdr" => answer["enlace_del_cdr"] }.reject { |_kind, url| url.to_s.empty? }.transform_values { |url| download(url) }
      end

      # Without the token
      def inspect = "#<#{self.class} ruc=#{@ruc}>"

      private

      def ready!(document)
        document.validate!
        # Not tried yet against an account: better than a wrong receipt
        raise InvalidDocument, [ "Los descuentos por línea todavía no se envían por NubeFacT" ] if document.lines.any? { |line| document.amount(line["discount"]).positive? }
        raise InvalidDocument, [ "El comprobante es del RUC #{document.issuer['ruc']} y la cuenta de NubeFacT es del #{@ruc}" ] if document.issuer["ruc"] != @ruc
      end

      # Sent before, or the number was used by another receipt (another system
      # with the same series): its amounts tell
      def existing(document)
        answer = query(document)
        igv, total = answer["cadena_para_codigo_qr"].to_s.split("|").map(&:strip).values_at(4, 5)
        same = [ igv, total ].map { |value| BigDecimal(value.to_s, exception: false) } == [ document.total(:igv), document.total(:payable) ]
        return result_of(answer) if same

        Result.new(status: "rejected", code: ALREADY_THERE.to_s, message: "NubeFacT ya tiene otro comprobante con el número #{document.full_number}: la serie se usó desde otro sistema")
      end

      def result_of(answer)
        code, errors = answer.values_at("codigo", "errors")
        return Result.new(status: "rejected", code: code.to_s, message: errors.to_s) if REFUSED.include?(code)
        raise AuthenticationError, "NubeFacT: #{errors}" if WRONG_ACCESS.include?(code)
        raise ProviderUnavailable, "NubeFacT: #{errors}" unless errors.to_s.empty?

        Result.new(status: status_of(answer), code: text(answer["sunat_responsecode"]), digest: text(answer["codigo_hash"]), ticket: answer["key"],
                   message: text(answer["sunat_description"]) || text(answer["sunat_soap_error"]))
      end

      def status_of(answer)
        return "accepted" if answer["aceptada_por_sunat"] == true

        Cdr::REJECTS.cover?(answer["sunat_responsecode"].to_i) ? "rejected" : "sent"
      end

      def text(value) = value.to_s.empty? ? nil : value.to_s

      def query(document)
        post(operacion: "consultar_comprobante", tipo_de_comprobante: TYPES.fetch(document.type), serie: document.series, numero: document.number)
      end

      def payload(document)
        {
          operacion: "generar_comprobante", tipo_de_comprobante: TYPES.fetch(document.type), serie: document.series, numero: document.number,
          sunat_transaction: document[:advance] || document.advances.any? ? WITH_ADVANCES : INTERNAL_SALE,
          **customer(document.customer),
          fecha_de_emision: date(document.issued_on), moneda: CURRENCIES.fetch(document.currency), porcentaje_de_igv: money(document.total(:igv_rate)),
          total_anticipo: (money(document.advances.sum(BigDecimal("0")) { |advance| document.amount(advance["value"]) }) if document.advances.any?),
          total_gravada: money(document.total(:taxable)), total_exonerada: money(document.total(:exempt)), total_inafecta: money(document.total(:unaffected)),
          total_igv: money(document.total(:igv)), total: money(document.total(:payable)),
          enviar_automaticamente_a_la_sunat: true, enviar_automaticamente_al_cliente: false, formato_de_pdf: @pdf,
          items: document.lines.map { |line| item(line) } + document.advances.map { |advance| advance_item(advance) },
          **credit(document), **modified(document.modifies)
        }.compact
      end

      def customer(data)
        data ||= { "document_type" => "-", "document_number" => "-", "name" => "CLIENTE VARIOS" }
        { cliente_tipo_de_documento: data["document_type"], cliente_numero_de_documento: data["document_number"],
          cliente_denominacion: data["name"].to_s[0, 100], cliente_direccion: data["address"].to_s[0, 100] }
      end

      def item(line)
        { unidad_de_medida: line["unit"], codigo: line["code"], descripcion: line["description"][0, 250], cantidad: plain(line["quantity"]),
          valor_unitario: plain(line["unit_value"]), precio_unitario: plain(line["unit_price"]), subtotal: plain(line["value"]),
          tipo_de_igv: TAX_TYPES.fetch(line["affectation"]), igv: plain(line["igv"]), total: plain(line["total"]), anticipo_regularizacion: false }.compact
      end

      # NubeFacT takes the advances as lines that deduct
      def advance_item(advance)
        affectation = Catalogs::BY_ADVANCE.fetch(advance["discount"]).affectation
        { unidad_de_medida: "ZZ", descripcion: "Anticipo #{advance['series']}-#{advance['number']}", cantidad: 1,
          valor_unitario: plain(advance["value"]), precio_unitario: plain(advance["total"]), subtotal: plain(advance["value"]),
          tipo_de_igv: TAX_TYPES.fetch(affectation), igv: plain(advance["igv"]), total: plain(advance["total"]),
          anticipo_regularizacion: true, anticipo_documento_serie: advance["series"], anticipo_documento_numero: advance["number"] }
      end

      def credit(document)
        return {} unless document.on_credit?

        installments = document.installments.each.with_index(1).map { |item, index| { cuota: index, fecha_de_pago: date(item["due_on"]), importe: plain(item["amount"]) } }
        { fecha_de_vencimiento: installments.last[:fecha_de_pago], medio_de_pago: "credito", venta_al_credito: installments }
      end

      def modified(original)
        return {} unless original

        { documento_que_se_modifica_tipo: TYPES.fetch(original["type"]), documento_que_se_modifica_serie: original["series"],
          documento_que_se_modifica_numero: original["number"], tipo_de_nota_de_credito: original["reason_code"].to_i, observaciones: original["reason"] }
      end

      def date(iso) = Date.iso8601(iso.to_s).strftime("%d-%m-%Y")
      def money(amount) = format("%.2f", amount)
      def plain(value) = value.is_a?(BigDecimal) ? value.to_s("F") : value

      # @return [Hash] the answer; with an error, its "errors" and "codigo"
      def post(body)
        response = @http.post(@url, JSON.generate(body), "Authorization" => @token, "Content-Type" => "application/json")
        answer = JSON.parse(response.body)
        return answer if answer.is_a?(Hash) && (response.status.between?(200, 299) || answer["codigo"])

        raise ProviderUnavailable, "NubeFacT respondió #{response.status}"
      rescue JSON::ParserError
        raise ProviderUnavailable, "NubeFacT respondió #{response.status} sin JSON"
      end

      # The links are public: the token is not sent, and they must be theirs
      def download(url)
        uri = URI.parse(url)
        raise ProviderUnavailable, "Enlace inesperado de NubeFacT" unless uri.is_a?(URI::HTTPS) && uri.host.to_s.match?(FILE_HOSTS)

        response = @http.get(url)
        raise ProviderUnavailable, "NubeFacT respondió #{response.status}" if response.status != 200 || response.body.empty?

        response.body
      rescue URI::InvalidURIError
        raise ProviderUnavailable, "Enlace inesperado de NubeFacT"
      end
    end
  end
end
