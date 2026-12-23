module SunatEmision
  # Enveloped XMLDSig signature (RSA-SHA256), inside the first extension. The
  # same receipt and certificate always give the same file, so sending it again
  # sends exactly what was sent before.
  class Signer
    DS = "http://www.w3.org/2000/09/xmldsig#".freeze
    C14N = "http://www.w3.org/TR/2001/REC-xml-c14n-20010315".freeze
    RSA_SHA256 = "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256".freeze
    SHA256 = "http://www.w3.org/2001/04/xmlenc#sha256".freeze

    Signed = Struct.new(:xml, :digest)

    def initialize(certificate)
      @certificate = certificate
    end

    # @return [Signed] the XML and its digest, which goes in the printed QR
    def call(xml)
      document = Nokogiri::XML(xml, &:strict)
      digest = Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(document.canonicalize))
      document.at_xpath("//*[local-name()='ExtensionContent']").add_child(template(digest))
      # Read again: the signed part takes the namespaces of the whole document
      document = Nokogiri::XML(raw(document), &:strict)
      info = document.at_xpath("//ds:SignedInfo", "ds" => DS)
      value = @certificate.key.sign(OpenSSL::Digest.new("SHA256"), info.canonicalize)
      document.at_xpath("//ds:SignatureValue", "ds" => DS).content = Base64.strict_encode64(value)
      Signed.new(raw(document), digest)
    end

    # The digest of a file already signed
    def self.digest_of(xml)
      Nokogiri::XML(xml).at_xpath("//ds:DigestValue", "ds" => DS)&.text
    end

    private

    def raw(document) = document.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML)

    # Without spaces between elements: they would be part of what is signed
    def template(digest)
      <<~XML.gsub(/\n\s*/, "")
        <ds:Signature xmlns:ds="#{DS}" Id="#{XmlBuilder::SIGNATURE_ID}">
          <ds:SignedInfo>
            <ds:CanonicalizationMethod Algorithm="#{C14N}"/>
            <ds:SignatureMethod Algorithm="#{RSA_SHA256}"/>
            <ds:Reference URI="">
              <ds:Transforms><ds:Transform Algorithm="#{DS}enveloped-signature"/></ds:Transforms>
              <ds:DigestMethod Algorithm="#{SHA256}"/>
              <ds:DigestValue>#{digest}</ds:DigestValue>
            </ds:Reference>
          </ds:SignedInfo>
          <ds:SignatureValue/>
          <ds:KeyInfo><ds:X509Data><ds:X509Certificate>#{Base64.strict_encode64(@certificate.certificate.to_der)}</ds:X509Certificate></ds:X509Data></ds:KeyInfo>
        </ds:Signature>
      XML
    end
  end
end
