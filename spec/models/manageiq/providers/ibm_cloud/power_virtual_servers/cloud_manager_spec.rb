describe ManageIQ::Providers::IbmCloud::PowerVirtualServers::CloudManager do
  it ".ems_type" do
    expect(described_class.ems_type).to eq('ibm_cloud_power_virtual_servers')
  end

  it ".description" do
    expect(described_class.description).to eq('IBM Power Systems Virtual Servers')
  end

  it "does not create orphaned network_manager" do
    ems = FactoryBot.create(:ems_ibm_cloud_power_virtual_servers_cloud)
    same_ems = ExtManagementSystem.find(ems.id)

    ems.destroy
    expect(ExtManagementSystem.count).to eq(0)

    same_ems.save!
    expect(ExtManagementSystem.count).to eq(0)
  end

  it "moves the network_manager to the same zone as the cloud_manager" do
    zone1 = FactoryBot.create(:zone)
    zone2 = FactoryBot.create(:zone)

    ems = FactoryBot.create(:ems_ibm_cloud_power_virtual_servers_cloud, :zone => zone1)
    expect(ems.network_manager.zone).to eq zone1
    expect(ems.network_manager.zone_id).to eq zone1.id

    ems.zone = zone2
    ems.save!
    ems.reload

    expect(ems.network_manager.zone).to eq zone2
    expect(ems.network_manager.zone_id).to eq zone2.id
  end

  describe ".verify_credentials monitoring region" do
    let(:token)       { double("token", :access_token => "tok") }
    let(:pvs_service) { {"crn" => "crn:v1:bluemix:public:power-iaas:lon04:a/acct:guid::"} }
    let(:args) do
      {
        "uid_ems"         => "pvs-guid",
        "authentications" => {"default" => {"auth_key" => "key"}},
        "endpoints"       => {"metrics" => {"options" => {"monitoring_instance_id" => "mon-guid"}}}
      }
    end

    before do
      allow(described_class).to receive(:raw_connect).and_return([token, pvs_service])
      require "ibm_cloud_resource_controller"
      api = double("resource_controller_api")
      allow(IbmCloudResourceController::ResourceControllerV2).to receive(:new).and_return(api)
      allow(api).to receive(:get_resource_instance).and_return(double(:result => {"crn" => monitoring_crn}))
    end

    context "when the Monitoring instance is in a different region" do
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:us-south:a/acct:guid::" }

      it "raises an error" do
        expect { described_class.verify_credentials(args) }
          .to raise_error(MiqException::MiqInvalidCredentialsError, /must be in the same region as this PowerVS workspace/)
      end
    end

    context "when the Monitoring instance is in the same region" do
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:eu-gb:a/acct:guid::" }

      it "passes" do
        expect(described_class.verify_credentials(args)).to be true
      end
    end

    context "when metrics are not enabled" do
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:us-south:a/acct:guid::" }

      it "skips the region check" do
        args.delete("endpoints")
        expect(described_class.verify_credentials(args)).to be true
      end
    end
  end

  describe "monitoring region check on save" do
    let(:zone)        { EvmSpecHelper.local_miq_server.zone }
    let(:token)       { double("token", :access_token => "tok") }
    let(:pvs_service) { {"crn" => "crn:v1:bluemix:public:power-iaas:lon04:a/acct:guid::"} }
    let(:params)      { {"name" => "pvs", "zone_id" => zone.id, "uid_ems" => "pvs-guid"} }
    let(:endpoints)   { [{"role" => "metrics", "options" => {"monitoring_instance_id" => "mon-guid"}}] }
    let(:auths)       { [{"authtype" => "default", "auth_key" => "key"}] }

    before do
      allow(described_class).to receive(:raw_connect).with("key", "pvs-guid").and_return([token, pvs_service])
      require "ibm_cloud_resource_controller"
      api = double("resource_controller_api")
      allow(IbmCloudResourceController::ResourceControllerV2).to receive(:new).and_return(api)
      allow(api).to receive(:get_resource_instance).and_return(double(:result => {"crn" => monitoring_crn}))
    end

    context "when the Monitoring instance is in a different region" do
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:us-south:a/acct:guid::" }

      it "rejects create_from_params and saves nothing" do
        expect { described_class.create_from_params(params, endpoints, auths) }
          .to raise_error(MiqException::MiqInvalidCredentialsError, /must be in the same region as this PowerVS workspace/)
        expect(described_class.count).to eq(0)
      end

      it "rejects edit_with_params and keeps the old endpoints" do
        ems = FactoryBot.create(:ems_ibm_cloud_power_virtual_servers_cloud, :uid_ems => "pvs-guid")

        expect { ems.edit_with_params({}, endpoints, auths) }
          .to raise_error(MiqException::MiqInvalidCredentialsError, /same region/)
        expect(ems.reload.endpoints.where(:role => "metrics")).to be_empty
      end
    end

    context "when the Monitoring instance is in the same region" do
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:eu-gb:a/acct:guid::" }

      it "creates the provider" do
        ems = described_class.create_from_params(params, endpoints, auths)
        expect(ems.reload.metrics_endpoint.options).to include("monitoring_instance_id" => "mon-guid")
      end

      it "does not call IBM Cloud again on an unrelated save" do
        ems = described_class.create_from_params(params, endpoints, auths)
        expect(described_class).to have_received(:raw_connect).once

        described_class.find(ems.id).update!(:name => "renamed")
        expect(described_class).to have_received(:raw_connect).once
      end
    end

    context "when no Monitoring instance is given" do
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:us-south:a/acct:guid::" }

      it "skips the region check" do
        described_class.create_from_params(params, [], auths)
        expect(described_class).not_to have_received(:raw_connect)
      end
    end
  end

  describe "#catalog_types" do
    let(:ems) { FactoryBot.create(:ems_ibm_cloud_power_virtual_servers_cloud) }

    it "catalog_types" do
      expect(ems.catalog_types["IbmCloud::PowerVirtualServers"]).to eq "IBM PowerVS"
    end
  end
end
