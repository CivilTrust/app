enum PartyRole {
  partyA,
  partyB;

  PartyRole get other => this == partyA ? partyB : partyA;
  String get label => this == partyA ? 'Bên A' : 'Bên B';
  String businessLabel(String templateId) => switch (templateId) {
    'loan-v1' => this == partyA ? 'Bên vay' : 'Bên cho vay',
    'lease-v1' => this == partyA ? 'Bên cho thuê' : 'Bên thuê',
    'settlement-v1' =>
      this == partyA ? 'Bên nhận tiền tất toán' : 'Bên thanh toán tất toán',
    _ => this == partyA ? 'Bên nhận cọc' : 'Bên đặt cọc',
  };
}
