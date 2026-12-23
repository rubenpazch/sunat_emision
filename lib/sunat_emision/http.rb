module SunatEmision
  # Everything that goes out, with short waits: the caller tries again later
  class Http
    Response = Struct.new(:status, :body)

    FAILURES = [ SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError, IOError, Net::ProtocolError ].freeze

    def initialize(open_timeout: 5, read_timeout: 40)
      @open_timeout = open_timeout
      @read_timeout = read_timeout
    end

    def post(url, body, headers)
      request(Net::HTTP::Post.new(uri(url), headers), body)
    end

    def get(url)
      request(Net::HTTP::Get.new(uri(url)))
    end

    private

    def uri(url)
      URI.parse(url).tap { |parsed| raise ArgumentError, "La dirección debe ser https" unless parsed.is_a?(URI::HTTPS) }
    end

    def request(request, body = nil)
      request.body = body
      target = request.uri
      response = Net::HTTP.start(target.host, target.port, use_ssl: true, open_timeout: @open_timeout, read_timeout: @read_timeout, max_retries: 0) { |http| http.request(request) }
      Response.new(response.code.to_i, response.body.to_s)
    rescue *FAILURES => e
      raise ProviderUnavailable, "#{target.host} no respondió (#{e.class})"
    end
  end
end
