/// Optional parcel insurance plans offered during post-delivery (UI only for now).
enum ParcelInsurancePlan {
  basic,
  middle,
  premium;

  String get title => switch (this) {
        ParcelInsurancePlan.basic => 'Basic Insurance',
        ParcelInsurancePlan.middle => 'Middle Insurance',
        ParcelInsurancePlan.premium => 'Premium Insurance',
      };

  String get providerLabel => switch (this) {
        ParcelInsurancePlan.basic => 'Handled by WWNGO',
        ParcelInsurancePlan.middle => 'External Insurance Company',
        ParcelInsurancePlan.premium => 'External Insurance Company',
      };
}
