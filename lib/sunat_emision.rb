require "base64"
require "bigdecimal"
require "bigdecimal/util"
require "date"
require "json"
require "net/http"
require "nokogiri"
require "openssl"
require "uri"
require "zlib"

# Electronic receipts of Peru. The same Document is sent straight to SUNAT,
# through an OSE or through NubeFacT: only the adapter changes, and all of them
# answer a Result.
module SunatEmision
  class Error < StandardError; end

  # The receipt is wrong: nothing was sent
  class InvalidDocument < Error
    attr_reader :errors

    def initialize(errors)
      @errors = errors
      super(errors.join(". "))
    end
  end

  # The certificate cannot be used: wrong password, expired, without its key
  class CertificateError < Error; end

  # There is no answer: it may have arrived or not. It is sent again later with
  # `retrying: true`, never with another number nor through another adapter.
  class ProviderUnavailable < Error; end

  # User, password or token refused. The receipt is fine and was not issued.
  class AuthenticationError < ProviderUnavailable; end
end

require_relative "sunat_emision/version"
require_relative "sunat_emision/catalogs"
require_relative "sunat_emision/ruc"
require_relative "sunat_emision/amount_in_words"
require_relative "sunat_emision/result"
require_relative "sunat_emision/document"
require_relative "sunat_emision/validator"
require_relative "sunat_emision/certificate"
require_relative "sunat_emision/xml_builder"
require_relative "sunat_emision/signer"
require_relative "sunat_emision/zip_file"
require_relative "sunat_emision/cdr"
require_relative "sunat_emision/http"
require_relative "sunat_emision/soap_client"
require_relative "sunat_emision/adapters/sunat"
require_relative "sunat_emision/adapters/ose"
require_relative "sunat_emision/adapters/nubefact"
require_relative "sunat_emision/adapters/simulated"

module SunatEmision
  ADAPTERS = { sunat: Adapters::Sunat, ose: Adapters::Ose, nubefact: Adapters::Nubefact, simulated: Adapters::Simulated }.freeze

  # @param name [Symbol, String] sunat, ose, nubefact or simulated
  def self.adapter(name, **settings)
    ADAPTERS.fetch(name.to_sym) { raise ArgumentError, "Adaptador desconocido: #{name}. Hay: #{ADAPTERS.keys.join(', ')}" }.new(**settings)
  end
end
