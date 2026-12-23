require "open3"
require "tmpdir"

RSpec.describe SunatEmision::ZipFile do
  it "makes a zip that other programs open" do
    Dir.mktmpdir do |folder|
      path = File.join(folder, "a.zip")
      File.binwrite(path, described_class.pack("20000000001-03-B001-1.xml", "<Ñ/>" * 500))
      output, status = Open3.capture2e("unzip", "-p", path)
      expect(status).to be_success
      expect(output.force_encoding("UTF-8")).to eq("<Ñ/>" * 500)
    end
  end

  # Flag 3: the sizes come after the content, as Java and SUNAT write them
  it "reads the answers of SUNAT: with folders, and the sizes at the end" do
    content = "<Respuesta/>"
    packed = Zlib::Deflate.new(9, -15).deflate(content, Zlib::FINISH)
    folder = "PK\x03\x04".b + [ 20, 0, 0, 0, 33, 0, 0, 0, 6, 0 ].pack("v5V3v2") + "dummy/"
    file = "PK\x03\x04".b + [ 20, 8, 8, 0, 33, 0, 0, 0, 5, 0 ].pack("v5V3v2") + "R.XML" + packed + "PK\x07\x08".b + [ Zlib.crc32(content), packed.bytesize, content.bytesize ].pack("V3")
    entry = ->(name, method, crc, sizes, start) { "PK\x01\x02".b + [ 20, 20, 8, method, 0, 33, crc, *sizes, name.bytesize, 0, 0, 0, 0, 0, start ].pack("v6V3v5V2") + name }
    central = entry["dummy/", 0, 0, [ 0, 0 ], 0] + entry["R.XML", 8, Zlib.crc32(content), [ packed.bytesize, content.bytesize ], folder.bytesize]
    zip = folder + file + central + "PK\x05\x06".b + [ 0, 0, 2, 2, central.bytesize, folder.bytesize + file.bytesize, 0 ].pack("v4V2v")
    expect(described_class.unpack(zip)).to eq(content)
    expect(described_class.unpack(zip, ".pdf")).to be_nil
  end

  it "refuses what is not a zip, is cut or grows too much" do
    good = described_class.pack("a.xml", "hola" * 50)
    expect { described_class.unpack("<html>") }.to raise_error(described_class::Damaged)
    expect { described_class.unpack(good.sub("PK\x01\x02".b, "XXXX".b)) }.to raise_error(described_class::Damaged)
    broken = good.dup.tap { |zip| zip.setbyte(38, zip.getbyte(38) ^ 0xff) }
    expect { described_class.unpack(broken) }.to raise_error(described_class::Damaged)
    stub_const("#{described_class}::MAX_SIZE", 100)
    expect { described_class.unpack(good) }.to raise_error(described_class::Damaged, /demasiado grande/)
    expect { described_class.inflate(Zlib::Deflate.new(9, -15).deflate("0" * 90_000, Zlib::FINISH)) }.to raise_error(described_class::Damaged, /demasiado grande/)
  end
end
