module SunatEmision
  # The last digit of a RUC checks the other ten (modulo 11)
  module Ruc
    WEIGHTS = [ 5, 4, 3, 2, 7, 6, 5, 4, 3, 2 ].freeze

    module_function

    def valid?(number)
      return false unless number.to_s.match?(/\A(10|15|16|17|20)\d{9}\z/)

      digits = number.to_s.chars.map(&:to_i)
      sum = WEIGHTS.each_with_index.sum { |weight, index| weight * digits[index] }
      (11 - sum % 11) % 10 == digits.last
    end
  end
end
