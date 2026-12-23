RSpec.describe SunatEmision::Signer do
  let(:signed) { described_class.new(certificate).call(SunatEmision::XmlBuilder.new(document).call) }

  # As who receives it does: takes the signature out and does the sums again
  def verify(text)
    xml = Nokogiri::XML(text)
    names = { "ds" => described_class::DS }
    info = xml.at_xpath("//ds:SignedInfo", names).canonicalize
    value = Base64.decode64(xml.at_xpath("//ds:SignatureValue", names).text)
    digest = xml.at_xpath("//ds:DigestValue", names).text
    key = OpenSSL::X509::Certificate.new(Base64.decode64(xml.at_xpath("//ds:X509Certificate", names).text)).public_key
    xml.at_xpath("//ds:Signature", names).remove
    { content: Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(xml.canonicalize)) == digest, signature: key.verify("SHA256", value, info) }
  end

  it "signs so that anybody can check it, with accents and symbols" do
    expect(verify(signed.xml)).to eq(content: true, signature: true)
    expect(signed.xml).to include("Montura &lt;1&gt; &amp; estuche")
  end

  it "shows any change made afterwards" do
    expect(verify(signed.xml.sub("118.00", "119.00"))).to eq(content: false, signature: true)
  end

  it "gives the same file for the same receipt, and its digest" do
    expect(described_class.new(certificate).call(SunatEmision::XmlBuilder.new(document).call).digest).to eq(signed.digest)
    expect(described_class.digest_of(signed.xml)).to eq(signed.digest)
  end
end
