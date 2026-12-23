require_relative "lib/sunat_emision/version"

Gem::Specification.new do |spec|
  spec.name = "sunat_emision"
  spec.version = SunatEmision::VERSION
  spec.authors = [ "Ruben Paz" ]
  spec.summary = "Comprobantes de pago electrónicos del Perú: directo a SUNAT, por un OSE o por NubeFacT"
  spec.description = "Valida, genera (UBL 2.1), firma y envía facturas, boletas y notas de crédito a SUNAT. " \
                     "El mismo comprobante sale directo a SUNAT, por un OSE o por NubeFacT, cambiando solo el adaptador."
  spec.homepage = "https://github.com/rubenpazch/sunat_emision"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }
  spec.files = Dir["lib/**/*.rb", "README.md", "CHANGELOG.md", "LICENSE.txt"]

  spec.add_dependency "base64", "~> 0.2"
  spec.add_dependency "bigdecimal", ">= 3.1", "< 5"
  spec.add_dependency "nokogiri", "~> 1.15"
end
