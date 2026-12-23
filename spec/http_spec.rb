RSpec.describe SunatEmision::Http do
  it "only goes out by https" do
    expect { described_class.new.get("http://example.org/a") }.to raise_error(ArgumentError, /https/)
  end

  it "says who did not answer, whatever happened" do
    [ SocketError, Errno::ECONNREFUSED, Net::ReadTimeout, OpenSSL::SSL::SSLError, EOFError ].each do |failure|
      allow(Net::HTTP).to receive(:start).and_raise(failure)
      expect { described_class.new.post("https://example.org/a", "x", {}) }.to raise_error(SunatEmision::ProviderUnavailable, /example.org no respondió/)
    end
  end

  it "waits little and does not repeat a request by itself" do
    allow(Net::HTTP).to receive(:start).and_return(instance_double(Net::HTTPOK, code: "200", body: "ok"))
    expect(described_class.new(read_timeout: 9).get("https://example.org/a")).to have_attributes(status: 200, body: "ok")
    expect(Net::HTTP).to have_received(:start).with("example.org", 443, use_ssl: true, open_timeout: 5, read_timeout: 9, max_retries: 0)
  end
end
