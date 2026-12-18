{ lib, ... }:

{
  # cloudflare has nested attributes without any attributes of their own
  imports = [ (lib.tf.provider "cloudflare_cloudflare") ];

  resource.cloudflare_zero_trust_access_policy.everyone = {
    account_id = "abc";
    name = "everyone";
    decision = "allow";
    include = [{ everyone = { }; }];
  };
}
