module SunatEmision
  module Adapters
    # Through an OSE: it takes the same signed XML and has the same service as
    # SUNAT, at its own address and with its own user. Needed by the main
    # taxpayers of 300 UIT or more (RS 044-2019).
    class Ose < Sunat
      # @param login [String] as the OSE gives it: some put the RUC in front
      # @param consult_url [String, nil] where it answers getStatusCdr, if it does
      def initialize(ruc:, certificate:, url:, login:, password:, consult_url: nil, http: Http.new)
        setup(ruc: ruc, certificate: certificate, login: login, password: password, http: http, send_url: url, consult_url: consult_url)
      end
    end
  end
end
