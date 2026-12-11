import React from 'react';
import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import fetchMock from 'fetch-mock';
import { renderWithRedux } from '@@spec-helpers/mountForm';

import ImportImageForm from '../../components/import-image-form/import-image-form';

describe('ImportImageForm', () => {
  const recordId = '1';
  const optionsUrl = '/api/providers';
  const providersUrl = '/api/providers?expand=resources&attributes=id,name,type';
  const diskTypesUrl = `/api/providers/${recordId}/cloud_volume_types?expand=resources&attributes=id,name`;
  const imagesUrl = '/api/cloud_templates?expand=resources&attributes=id,name&filter[]=ems_id=2';
  const bucketsUrl = '/api/cloud_object_store_containers?expand=resources&attributes=name,ems_id&filter[]=ems_id=3';
  const postUrl = '/api/cloud_templates';

  let dispatchSpy;
  let addFlashSpy;
  let originalRecord;

  const renderForm = () => renderWithRedux(<ImportImageForm />);

  const submitForm = async() => {
    const call = dispatchSpy.mock.calls.find(([action]) => action.type === 'FormButtons.callbacks');
    await waitFor(() => { call[0].payload.addClicked(); });
  };

  const selectOption = async(user, label, optionName) => {
    const select = await screen.findByRole('combobox', { name: label });
    await within(select).findByRole('option', { name: optionName });
    await user.selectOptions(select, optionName);
  };

  const optionNames = (select) => within(select).getAllByRole('option').map((option) => option.textContent);

  beforeAll(() => {
    fetchMock.mockGlobal();
  });

  beforeEach(() => {
    originalRecord = ManageIQ.record;
    ManageIQ.record = { recordId };
    dispatchSpy = jest.spyOn(ManageIQ.redux.store, 'dispatch');
    addFlashSpy = jest.spyOn(window, 'add_flash').mockImplementation(() => true);

    // The form re-fetches providers and disk types on every render, so these routes must be reusable.
    fetchMock.route({ method: 'OPTIONS', url: optionsUrl }, {
      data: {
        supported_providers: [
          { type: 'Foo::CloudManager', kind: 'cloud' },
          { type: 'Foo::StorageManager', kind: 'storage' },
        ],
      },
    });
    fetchMock.get(providersUrl, {
      resources: [
        { id: '2', name: 'cloud-provider', type: 'Foo::CloudManager' },
        { id: '3', name: 'storage-provider', type: 'Foo::StorageManager' },
        { id: '4', name: 'unsupported-provider', type: 'Bar::InfraManager' },
      ],
    });
    fetchMock.get(diskTypesUrl, { resources: [{ id: '30', name: 'tier1' }] });
    fetchMock.get(imagesUrl, { resources: [{ id: '10', name: 'image10' }] });
    fetchMock.get(bucketsUrl, { resources: [{ id: '20', name: 'bucket20' }] });
  });

  afterEach(() => {
    ManageIQ.record = originalRecord;
    dispatchSpy.mockRestore();
    addFlashSpy.mockRestore();
    fetchMock.removeRoutes();
    fetchMock.callHistory.clear();
  });

  it('initializes the form buttons', async() => {
    renderForm();

    await waitFor(() => {
      expect(dispatchSpy).toHaveBeenCalledWith({
        type: 'FormButtons.init',
        payload: { newRecord: true, pristine: true },
      });
      expect(dispatchSpy).toHaveBeenCalledWith({
        type: 'FormButtons.customLabel',
        payload: 'Import',
      });
      expect(dispatchSpy).toHaveBeenCalledWith({
        type: 'FormButtons.callbacks',
        payload: { addClicked: expect.any(Function) },
      });
    });
  });

  it('only shows the source provider type field until a type is chosen', async() => {
    renderForm();

    const type = await screen.findByRole('combobox', { name: 'Choose source provider type' });
    expect(optionNames(type)).toEqual(['<Choose>', 'PowerVC', 'PowerVS', 'COS']);
    expect(screen.getAllByRole('combobox')).toHaveLength(1);
  });

  it('loads the providers and disk types on render, without fetching images or buckets', async() => {
    renderForm();

    await screen.findByRole('combobox', { name: 'Choose source provider type' });
    await waitFor(() => {
      expect(fetchMock.callHistory.called(providersUrl)).toBe(true);
      expect(fetchMock.callHistory.called(diskTypesUrl)).toBe(true);
    });
    expect(fetchMock.callHistory.called(imagesUrl)).toBe(false);
    expect(fetchMock.callHistory.called(bucketsUrl)).toBe(false);
  });

  it('shows no further fields for PowerVS', async() => {
    const user = userEvent.setup();
    renderForm();

    await selectOption(user, 'Choose source provider type', 'PowerVS');

    expect(screen.getAllByRole('combobox')).toHaveLength(1);
  });

  describe('PowerVC', () => {
    it('shows the PowerVC fields and defaults the workflow timeout to 3 hours', async() => {
      const user = userEvent.setup();
      renderForm();

      await selectOption(user, 'Choose source provider type', 'PowerVC');

      expect(await screen.findByRole('combobox', { name: 'Choose source provider' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Choose source image' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Choose transient storage' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Choose storage bucket' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Choose disk type' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Workflow max. timeout' })).toHaveValue('3');
      expect(screen.getByRole('checkbox', { name: 'Keep OVA file on completion' })).not.toBeChecked();
    });

    it('lists cloud providers as sources and storage providers as transient storage', async() => {
      const user = userEvent.setup();
      renderForm();

      await selectOption(user, 'Choose source provider type', 'PowerVC');
      const source = await screen.findByRole('combobox', { name: 'Choose source provider' });
      const storage = await screen.findByRole('combobox', { name: 'Choose transient storage' });

      await waitFor(() => expect(optionNames(source)).toContain('cloud-provider'));
      await waitFor(() => expect(optionNames(storage)).toContain('storage-provider'));

      expect(optionNames(source)).not.toContain('storage-provider');
      expect(optionNames(source)).not.toContain('unsupported-provider');
      expect(optionNames(storage)).not.toContain('cloud-provider');
      expect(optionNames(storage)).not.toContain('unsupported-provider');
    });

    it('loads the images after a source provider is selected', async() => {
      const user = userEvent.setup();
      renderForm();

      await selectOption(user, 'Choose source provider type', 'PowerVC');
      await selectOption(user, 'Choose source provider', 'cloud-provider');

      await waitFor(() => expect(fetchMock.callHistory.called(imagesUrl)).toBe(true));
      expect(fetchMock.callHistory.called(bucketsUrl)).toBe(false);
      const images = await screen.findByRole('combobox', { name: 'Choose source image' });
      await waitFor(() => expect(optionNames(images)).toContain('image10'));
    });

    it('loads the buckets after a transient storage is selected', async() => {
      const user = userEvent.setup();
      renderForm();

      await selectOption(user, 'Choose source provider type', 'PowerVC');
      await selectOption(user, 'Choose transient storage', 'storage-provider');

      await waitFor(() => expect(fetchMock.callHistory.called(bucketsUrl)).toBe(true));
      expect(fetchMock.callHistory.called(imagesUrl)).toBe(false);
      const buckets = await screen.findByRole('combobox', { name: 'Choose storage bucket' });
      await waitFor(() => expect(optionNames(buckets)).toContain('bucket20'));
    });

    it('posts the import request and flashes a confirmation', async() => {
      const user = userEvent.setup();
      fetchMock.postOnce(postUrl, {});
      renderForm();

      await selectOption(user, 'Choose source provider type', 'PowerVC');
      await selectOption(user, 'Choose source provider', 'cloud-provider');
      await selectOption(user, 'Choose source image', 'image10');
      await selectOption(user, 'Choose transient storage', 'storage-provider');
      await selectOption(user, 'Choose storage bucket', 'bucket20');
      await selectOption(user, 'Choose disk type', 'tier1');
      await submitForm();

      await waitFor(() => expect(fetchMock.callHistory.called(postUrl, { method: 'POST' })).toBe(true));
      const body = JSON.parse(fetchMock.callHistory.lastCall(postUrl, { method: 'POST' }).options.body);
      expect(body).toEqual({
        provider_type: 'PowerVC',
        src_provider_id: '2',
        src_image_id: '10',
        obj_storage_id: '3',
        bucket_id: '20',
        disk_type_id: '30',
        timeout: 3,
        action: 'import',
        dst_provider_id: recordId,
      });

      await waitFor(() => expect(addFlashSpy).toHaveBeenCalledWith('Image Import Request Submitted!'));
    });

    it('does not post when required fields are missing', async() => {
      const user = userEvent.setup();
      fetchMock.postOnce(postUrl, {});
      renderForm();

      await selectOption(user, 'Choose source provider type', 'PowerVC');
      await screen.findByRole('combobox', { name: 'Choose source provider' });
      await submitForm();

      expect(fetchMock.callHistory.called(postUrl, { method: 'POST' })).toBe(false);
      expect(addFlashSpy).not.toHaveBeenCalled();
    });
  });

  describe('COS', () => {
    it('shows the COS fields and defaults the workflow timeout to 3 hours', async() => {
      const user = userEvent.setup();
      renderForm();

      await selectOption(user, 'Choose source provider type', 'COS');

      expect(await screen.findByRole('combobox', { name: 'Choose cloud object storage' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Choose storage bucket' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Choose disk type' })).toBeInTheDocument();
      expect(screen.getByRole('combobox', { name: 'Workflow max. timeout' })).toHaveValue('3');
      expect(screen.queryByRole('combobox', { name: 'Choose source image' })).not.toBeInTheDocument();
    });

    it('loads the buckets after a cloud object storage is selected', async() => {
      const user = userEvent.setup();
      renderForm();

      await selectOption(user, 'Choose source provider type', 'COS');
      await selectOption(user, 'Choose cloud object storage', 'storage-provider');

      await waitFor(() => expect(fetchMock.callHistory.called(bucketsUrl)).toBe(true));
      const buckets = await screen.findByRole('combobox', { name: 'Choose storage bucket' });
      await waitFor(() => expect(optionNames(buckets)).toContain('bucket20'));
    });

    it('posts the import request and flashes a confirmation', async() => {
      const user = userEvent.setup();
      fetchMock.postOnce(postUrl, {});
      renderForm();

      await selectOption(user, 'Choose source provider type', 'COS');
      await selectOption(user, 'Choose cloud object storage', 'storage-provider');
      await selectOption(user, 'Choose storage bucket', 'bucket20');
      await selectOption(user, 'Choose disk type', 'tier1');
      await submitForm();

      await waitFor(() => expect(fetchMock.callHistory.called(postUrl, { method: 'POST' })).toBe(true));
      const body = JSON.parse(fetchMock.callHistory.lastCall(postUrl, { method: 'POST' }).options.body);
      expect(body).toEqual({
        provider_type: 'COS',
        obj_storage_id_cos: '3',
        bucket_id_cos: '20',
        disk_type_id_cos: '30',
        timeout_cos: 3,
        action: 'import',
        dst_provider_id: recordId,
      });

      await waitFor(() => expect(addFlashSpy).toHaveBeenCalledWith('Image Import Request Submitted!'));
    });
  });
});
