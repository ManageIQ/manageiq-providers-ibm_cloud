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

  describe "#verify_credentials monitoring region" do
    let(:token)       { double("token", :access_token => "tok") }
    let(:pvs_service) { {"crn" => "crn:v1:bluemix:public:power-iaas:lon04:a/acct:guid::"} }

    before do
      allow(ems).to receive(:connect)
      allow(ems).to receive(:authentication_key).and_return("key")
      allow(described_class).to receive(:raw_connect).and_return([token, pvs_service])
      require "ibm_cloud_resource_controller"
      api = double("resource_controller_api")
      allow(IbmCloudResourceController::ResourceControllerV2).to receive(:new).and_return(api)
      allow(api).to receive(:get_resource_instance).and_return(double(:result => {"crn" => monitoring_crn}))
    end

    context "with a Monitoring endpoint" do
      let(:ems) { FactoryBot.create(:ems_ibm_cloud_power_virtual_servers_cloud_with_metrics, :uid_ems => "pvs-guid") }

      context "in a different region" do
        let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:us-south:a/acct:guid::" }

        it "raises an error" do
          expect { ems.verify_credentials }
            .to raise_error(MiqException::MiqInvalidCredentialsError, /must be in the same region as this PowerVS workspace/)
        end
      end

      context "in the same region" do
        let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:eu-gb:a/acct:guid::" }

        it "passes" do
          expect(ems.verify_credentials).to be true
        end
      end
    end

    context "without a Monitoring endpoint" do
      let(:ems)            { FactoryBot.create(:ems_ibm_cloud_power_virtual_servers_cloud, :uid_ems => "pvs-guid") }
      let(:monitoring_crn) { "crn:v1:bluemix:public:sysdig-monitor:us-south:a/acct:guid::" }

      it "skips the region check" do
        expect(ems.verify_credentials).to be true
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
