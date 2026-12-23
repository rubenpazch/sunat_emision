module SunatEmision
  module Adapters
    # For development and tests: checks the receipt, accepts it and sends nothing
    class Simulated
      def initialize(**); end

      def send_document(document, retrying: false)
        document.validate!
        Result.new(status: "accepted", code: "0", message: "Aceptado por el emisor simulado: sin valor tributario",
                   digest: Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(JSON.generate(document.data))), ticket: "SIM-#{document.file_name}")
      end

      def check(document) = send_document(document)
      def files(_document) = {}
    end
  end
end
