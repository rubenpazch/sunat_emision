module SunatEmision
  # The web service of SUNAT, which the OSE copy: SOAP with a WS-Security user
  class SoapClient
    # What it answers instead of a receipt
    class Fault < Error
      attr_reader :code

      def initialize(code, message)
        @code = code
        super(message)
      end
    end

    def initialize(user:, password:, http: Http.new)
      @user = user
      @password = password
      @http = http
    end

    # @return [Nokogiri::XML::Document] without namespaces
    def call(url, operation, parameters)
      response = @http.post(url, envelope(operation, parameters), "Content-Type" => "text/xml; charset=utf-8", "SOAPAction" => "urn:#{operation}")
      raise AuthenticationError, "SUNAT no aceptó el usuario o la clave SOL" if response.status == 401

      document = Nokogiri::XML(response.body).remove_namespaces!
      fault = document.at_xpath("//Fault")
      raise Fault.new(*fault_parts(fault)) if fault
      raise ProviderUnavailable, "SUNAT respondió #{response.status}" unless response.status == 200 && document.at_xpath("//Body")

      document
    end

    def inspect = "#<SunatEmision::SoapClient>"

    private

    # The number comes in the code («Client.2335») or in the text («0100»)
    def fault_parts(fault)
      code, text = %w[faultcode faultstring].map { |name| fault.at_xpath("./#{name}")&.text.to_s.strip }
      detail = fault.at_xpath("./detail//message")&.text.to_s.strip
      number = code[/\d{4}/] || text[/\A\d{4}\b/]
      message = [ text, detail ].reject { |part| part.empty? || part == number }.uniq.join(": ")
      [ number, message.empty? ? "SUNAT no dio el motivo" : message ]
    end

    # The parameters go without a namespace, as the service declares them
    def envelope(operation, parameters)
      Nokogiri::XML::Builder.new(encoding: "UTF-8", namespace_inheritance: false) do |xml|
        xml["soapenv"].Envelope("xmlns:soapenv" => "http://schemas.xmlsoap.org/soap/envelope/", "xmlns:ser" => "http://service.sunat.gob.pe",
                                "xmlns:wsse" => "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd") do
          xml["soapenv"].Header do
            xml["wsse"].Security { xml["wsse"].UsernameToken { xml["wsse"].Username @user; xml["wsse"].Password @password } }
          end
          xml["soapenv"].Body do
            xml["ser"].public_send(operation) { parameters.each { |name, value| xml.parent.add_child(xml.doc.create_element(name.to_s, value.to_s)) } }
          end
        end
      end.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML)
    end
  end
end
